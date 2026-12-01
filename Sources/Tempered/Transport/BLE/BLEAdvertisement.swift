import Foundation

/// One sighting of a keyboard, in the app's own terms.
///
/// A plain value rather than a `CBPeripheral` + advertisement dictionary, for the
/// reason the ticket gives for every other decision here: the filter that decides
/// "is this a Studio keyboard" must be provable in a unit test, and a test cannot
/// invent a `CBPeripheral`. `CoreBluetoothDriver` builds one of these from what
/// CoreBluetooth handed it.
///
/// There are two ways a keyboard can be sighted, and they are the same type on
/// purpose — one filter and one row-building rule for both:
///
/// - **Advertised.** The scan received a packet: real service list, real RSSI.
///   This is how a keyboard that is *not* connected to the Mac is found.
/// - **Already connected** (`BLEAdvertisement.alreadyConnected`). The keyboard is
///   connected to this Mac as a HID device, and while it is, its advertisement
///   packet carries only battery and HID — the Studio service is absent from the
///   advertising data, even though the GATT server serves it. So
///   `scanForPeripherals(withServices:)` filters it out at the OS level before
///   `BLEScanFilter` sees anything, and the only way to offer it is
///   `CBCentralManager.retrieveConnectedPeripherals(withServices:)`, which asks
///   the OS for connected peripherals exposing the Studio service. No packet, no
///   RSSI.
struct BLEAdvertisement: Equatable, Sendable {
    /// The peripheral's identifier. Stable for a pairing on this Mac, which is
    /// what lets a reconnect address the same keyboard — and what makes the two
    /// sources above collapse into one row.
    let peripheralID: UUID

    /// The name the keyboard reported: the advertisement's local name, or the
    /// peripheral's own name when the sighting came from the connected set.
    let advertisedName: String?

    /// The service UUIDs the sighting proves. For an advertisement, the packet's
    /// list; for the connected set, the Studio service alone — the OS matched the
    /// query on it.
    let serviceUUIDs: [BLEUUID]

    /// Signal strength in dBm, or `nil` when this sighting measured none — which
    /// is every sighting of a keyboard that is already connected to the Mac.
    ///
    /// Optional rather than a made-up number: "not measured" and "−40 dBm" are
    /// different facts, and inventing one of them would be a lie a later UI would
    /// print.
    let signalStrength: Int?

    /// Whether the keyboard is accepting a connection. A peripheral that is not
    /// connectable is not offered: a Connect button that cannot work is worse
    /// than no button.
    let isConnectable: Bool
}

extension BLEAdvertisement {
    /// The sighting for a peripheral the central manager reports as **already
    /// connected to this Mac** and exposing the Studio service.
    ///
    /// - Parameters:
    ///   - peripheralID: the peripheral's identifier, so this row is the same row
    ///     an advertisement for the same keyboard would produce.
    ///   - name: the peripheral's own name (`CBPeripheral.name`), which is what
    ///     the OS has cached for it. `nil` becomes the row fallback, exactly as a
    ///     nameless advertisement does.
    static func alreadyConnected(peripheralID: UUID, name: String?) -> BLEAdvertisement {
        BLEAdvertisement(
            peripheralID: peripheralID,
            advertisedName: name,
            // The query itself was filtered on the Studio service, so the OS has
            // already proved the service is there. Nothing else is claimed: this
            // is not a packet, so there is no service list to copy.
            serviceUUIDs: [StudioBLEService.service],
            signalStrength: nil,
            isConnectable: true
        )
    }
}

/// One keyboard the connect screen can offer, by name.
struct BLEKeyboard: Identifiable, Equatable, Sendable {
    /// What the keyboard is called when it advertises no name.
    ///
    /// A keyboard with the Studio service but no local name is still a keyboard
    /// Tempered can connect to, so it is listed rather than hidden — but the row
    /// must not pretend to know what it is. (Every ZMK build this project targets
    /// sets `CONFIG_BT_DEVICE_NAME`, so this is the exception, not the rule.)
    static let unnamed = "Unnamed Studio keyboard"

    /// The peripheral identifier, which is also the row's identity.
    let id: UUID

    /// The name the keyboard reported, or `BLEKeyboard.unnamed`.
    let name: String

    /// Signal strength in dBm, or `nil` when the sighting that created or last
    /// refreshed this row measured none (a keyboard already connected to the Mac).
    let signalStrength: Int?

    /// Whether the row shows a name the keyboard actually reported, rather than
    /// the fallback.
    var hasAdvertisedName: Bool { name != BLEKeyboard.unnamed }

    /// Folds a second sighting of the same keyboard into one row.
    ///
    /// Two sources can report one keyboard — it advertises while it is not
    /// connected to the Mac, and it is retrieved from the connected set while it
    /// is — so the row has to survive both without losing what either proved:
    ///
    /// - **The name**: a sighting with a real name wins over one without, and
    ///   between two real names the newer one wins (a keyboard can be renamed).
    /// - **The signal strength**: a measured strength is never replaced by "not
    ///   measured".
    /// - Everything else (identity) is the same, because it is the same keyboard.
    func merged(with sighting: BLEKeyboard) -> BLEKeyboard {
        BLEKeyboard(
            id: id,
            name: sighting.hasAdvertisedName ? sighting.name : name,
            signalStrength: sighting.signalStrength ?? signalStrength
        )
    }
}

/// The rule that decides which sightings become rows: filtered on the Studio
/// service, whichever source reported them.
///
/// CoreBluetooth is asked to filter too — `scanForPeripherals(withServices:)` for
/// advertisements, `retrieveConnectedPeripherals(withServices:)` for keyboards
/// already connected to the Mac — but the rule is stated here as well so it is
/// testable and so a future change to either CoreBluetooth call cannot quietly
/// start listing every BLE device on the desk. Nothing about a name, an RSSI or a
/// vendor is consulted: the Studio service is the only evidence that a peripheral
/// speaks Studio.
enum BLEScanFilter {
    /// Whether `advertisement` is a keyboard Tempered can open a session with.
    static func isStudioKeyboard(_ advertisement: BLEAdvertisement) -> Bool {
        advertisement.isConnectable
            && advertisement.serviceUUIDs.contains { StudioBLEService.isStudioService($0) }
    }

    /// The row for this advertisement, or `nil` when it is not a Studio keyboard.
    static func keyboard(from advertisement: BLEAdvertisement) -> BLEKeyboard? {
        guard isStudioKeyboard(advertisement) else { return nil }
        return keyboard(advertising: advertisement)
    }

    /// The row for an advertisement that is already known to be a Studio keyboard.
    static func keyboard(advertising advertisement: BLEAdvertisement) -> BLEKeyboard {
        let advertised = advertisement.advertisedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (advertised?.isEmpty == false ? advertised : nil) ?? BLEKeyboard.unnamed
        return BLEKeyboard(
            id: advertisement.peripheralID,
            name: name,
            signalStrength: advertisement.signalStrength
        )
    }
}

/// The scan's accumulated result: one row per keyboard, newest signal strength,
/// in a stable order.
///
/// A scan reports the same peripheral many times. Folding those into one row is a
/// decision, so it lives here — pure, ordered and testable — instead of inside a
/// view or a CoreBluetooth delegate.
struct BLEKeyboardList: Equatable, Sendable {
    private(set) var keyboards: [BLEKeyboard] = []

    init(_ keyboards: [BLEKeyboard] = []) {
        self.keyboards = keyboards.sorted(by: Self.isOrderedBefore)
    }

    /// Whether the list is empty.
    var isEmpty: Bool { keyboards.isEmpty }

    /// Folds one sighting in. A non-Studio peripheral is rejected; a keyboard
    /// already listed is refreshed rather than duplicated, whichever source the
    /// sighting came from — the advertising scan and the connected set are two
    /// ways to see one keyboard, not two keyboards.
    ///
    /// - Returns: whether the list changed, so a caller can skip a redraw.
    @discardableResult
    mutating func ingest(_ advertisement: BLEAdvertisement) -> Bool {
        guard let keyboard = BLEScanFilter.keyboard(from: advertisement) else { return false }

        if let index = keyboards.firstIndex(where: { $0.id == keyboard.id }) {
            let merged = keyboards[index].merged(with: keyboard)
            guard merged != keyboards[index] else { return false }
            keyboards[index] = merged
            keyboards.sort(by: Self.isOrderedBefore)
            return true
        }

        keyboards.append(keyboard)
        keyboards.sort(by: Self.isOrderedBefore)
        return true
    }

    /// Drops a keyboard that has gone away, as CoreBluetooth reports when a
    /// `didDiscover` is followed by the peripheral leaving range.
    @discardableResult
    mutating func remove(id: UUID) -> Bool {
        let before = keyboards.count
        keyboards.removeAll { $0.id == id }
        return keyboards.count != before
    }

    mutating func removeAll() {
        keyboards.removeAll()
    }

    /// The keyboard with this identifier, if the scan has seen it.
    func keyboard(id: UUID) -> BLEKeyboard? {
        keyboards.first { $0.id == id }
    }

    /// Name first — the user picks by name — with the identifier as the tiebreak
    /// so two keyboards that share a name never swap places between redraws.
    private static func isOrderedBefore(_ left: BLEKeyboard, _ right: BLEKeyboard) -> Bool {
        let leftName = left.name.localizedCaseInsensitiveCompare(right.name)
        if leftName != .orderedSame { return leftName == .orderedAscending }
        return left.id.uuidString < right.id.uuidString
    }
}
