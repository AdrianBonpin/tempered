import Foundation

/// One advertisement a BLE scan reported, in the app's own terms.
///
/// A plain value rather than a `CBPeripheral` + advertisement dictionary, for the
/// reason the ticket gives for every other decision here: the filter that decides
/// "is this a Studio keyboard" must be provable in a unit test, and a test cannot
/// invent a `CBPeripheral`. `CoreBluetoothDriver` builds one of these from what
/// CoreBluetooth handed it.
struct BLEAdvertisement: Equatable, Sendable {
    /// The peripheral's identifier. Stable for a pairing on this Mac, which is
    /// what lets a reconnect address the same keyboard.
    let peripheralID: UUID

    /// The name the keyboard advertised, if it advertised one at all.
    let advertisedName: String?

    /// The service UUIDs in the advertisement packet.
    let serviceUUIDs: [BLEUUID]

    /// Signal strength in dBm, as last reported.
    let signalStrength: Int

    /// Whether the keyboard is accepting a connection. A peripheral that is not
    /// connectable is not offered: a Connect button that cannot work is worse
    /// than no button.
    let isConnectable: Bool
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

    /// The advertised name, or `BLEKeyboard.unnamed`.
    let name: String

    /// Signal strength in dBm, for ordering equally-named keyboards.
    let signalStrength: Int

    /// Whether the row shows a name the keyboard actually advertised.
    var hasAdvertisedName: Bool { name != BLEKeyboard.unnamed }
}

/// The rule that decides which advertisements become rows: scan filtered on the
/// Studio service.
///
/// CoreBluetooth is asked to filter too (`scanForPeripherals(withServices:)`), but
/// the rule is stated here as well so it is testable and so a future change to
/// the CoreBluetooth call cannot quietly start listing every BLE device on the
/// desk. Nothing about a name, an RSSI or a vendor is consulted: the advertised
/// Studio service is the only evidence that a peripheral speaks Studio.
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

    /// Folds one advertisement in. A non-Studio peripheral, or one already
    /// listed, leaves the list unchanged; a keyboard already listed has its name
    /// and signal strength refreshed (a keyboard can be renamed, and RSSI moves).
    ///
    /// - Returns: whether the list changed, so a caller can skip a redraw.
    @discardableResult
    mutating func ingest(_ advertisement: BLEAdvertisement) -> Bool {
        guard let keyboard = BLEScanFilter.keyboard(from: advertisement) else { return false }

        if let index = keyboards.firstIndex(where: { $0.id == keyboard.id }) {
            guard keyboards[index].name != keyboard.name
                || keyboards[index].signalStrength != keyboard.signalStrength
            else { return false }
            keyboards[index] = keyboard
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
