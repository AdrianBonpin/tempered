import Foundation

/// A 128-bit Bluetooth UUID, compared as the value it is.
///
/// Deliberately not `CBUUID`: the scan filter, the keyboard list and their tests
/// have no business importing CoreBluetooth (a framework the test bundle cannot
/// exercise anyway). `CoreBluetoothDriver` converts at its edge, which is the
/// only place a `CBUUID` exists.
struct BLEUUID: Hashable, Sendable, CustomStringConvertible {
    /// The UUID in its canonical lowercased 128-bit form, so two spellings of the
    /// same UUID are one value.
    let value: String

    init(_ raw: String) {
        value = raw.lowercased()
    }

    var description: String { value }
}

/// The ZMK Studio GATT profile, as the firmware publishes it.
///
/// Recovered from the firmware's service declaration, not inferred — see the
/// spec's "Transports" decision and the README's wire-discipline table:
///
/// - **Service**: `00000000-0196-6107-c967-c5cfb1c2482a`
/// - **Characteristic**: `00000001-0196-6107-c967-c5cfb1c2482a` — the same base
///   with the first field incremented, which is how the firmware's table reads.
///
/// One characteristic carries both directions: the client writes Frames to it
/// and the keyboard answers with GATT **indications** on it. That is why the
/// transport below handles writes and indications, and nothing else.
enum StudioBLEService {
    /// The advertised service the scan is filtered on. A keyboard that does not
    /// advertise it cannot carry Studio, so it is never listed.
    static let service = BLEUUID("00000000-0196-6107-c967-c5cfb1c2482a")

    /// The characteristic Frames are written to and indications arrive on.
    static let characteristic = BLEUUID("00000001-0196-6107-c967-c5cfb1c2482a")

    /// Whether an advertised service UUID is the Studio service.
    static func isStudioService(_ uuid: BLEUUID) -> Bool {
        uuid == service
    }

    /// Whether a discovered characteristic is the Studio characteristic.
    static func isStudioCharacteristic(_ uuid: BLEUUID) -> Bool {
        uuid == characteristic
    }
}
