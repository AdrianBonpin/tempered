import SwiftProtobuf
import XCTest
@testable import Tempered

/// Pins the bundled Temper Physical Layout to the firmware's declared geometry.
///
/// Every number below is transcribed by hand from
/// `firmware/temper.dtsi` (the vendored
/// `boards/shields/temper/temper.dtsi`), **not** from
/// `TemperLayout.swift` — so a generator that silently misreads the source,
/// reorders keys, or drops a rotation fails here rather than painting a wrong
/// keycap months later. The dtsi cell for each key is quoted next to it.
///
/// Units are the firmware's: centi-units (100 = one key unit) and
/// centi-degrees (1500 = 15°), which is also what the protocol reports.
final class TemperLayoutTests: XCTestCase {
    /// The declared layout node's `display-name` and key count.
    func testBundledLayoutIsTheDeclaredDefaultLayout() {
        XCTAssertEqual(TemperLayout.name, "Default Layout")
        XCTAssertEqual(TemperLayout.keys.count, 36)
        XCTAssertEqual(TemperLayout.physicalLayout.name, TemperLayout.name)
        XCTAssertEqual(TemperLayout.physicalLayout.keys.count, 36)
    }

    /// A spread of keys across the four thumb-and-three-row positions: the
    /// outermost of the top row, a mid-row key, the unrotated neighbours of the
    /// thumb fan, and the last key. Cells quoted from the dtsi.
    func testKeyGeometryMatchesTheDevicetree() {
        // index, then <&key_physical_attrs w h x y r rx ry> as declared.
        let expected: [(index: Int, w: Int32, h: Int32, x: Int32, y: Int32, r: Int32, rx: Int32, ry: Int32)] = [
            (0, 100, 100, 0, 106, 0, 0, 0),  // 100 100    0  106     0   0   0
            (5, 100, 100, 893, 53, 0, 0, 0),  // 100 100  893   53     0   0   0
            (9, 100, 100, 1293, 106, 0, 0, 0),  // 100 100 1293  106     0   0   0
            (14, 100, 100, 400, 153, 0, 0, 0),  // 100 100  400  153     0   0   0
            (22, 100, 100, 200, 200, 0, 0, 0),  // 100 100  200  200     0   0   0
            (29, 100, 100, 1293, 306, 0, 0, 0),  // 100 100 1293  306     0   0   0
            (30, 100, 100, 267, 356, 0, 0, 0),  // 100 100  267  356     0   0   0
            (35, 100, 100, 1026, 356, 0, 0, 0),  // 100 100 1026  356     0   0   0
        ]

        for key in expected {
            let actual = TemperLayout.keys[key.index]
            XCTAssertEqual(actual.width, key.w, "key \(key.index) width")
            XCTAssertEqual(actual.height, key.h, "key \(key.index) height")
            XCTAssertEqual(actual.x, key.x, "key \(key.index) x")
            XCTAssertEqual(actual.y, key.y, "key \(key.index) y")
            XCTAssertEqual(actual.r, key.r, "key \(key.index) r")
            XCTAssertEqual(actual.rx, key.rx, "key \(key.index) rx")
            XCTAssertEqual(actual.ry, key.ry, "key \(key.index) ry")
        }
    }

    /// The four thumb keys are the only rotated ones, and each carries an
    /// explicit rotation origin. The two right-hand keys rotate *negatively*:
    /// the dtsi writes them as `(-3000)` and `(-1500)` because a bare negative
    /// is not valid devicetree cell syntax, and a parser that ignores the
    /// parentheses reads them as +3000/+1500 and mirrors the thumb fan.
    func testThumbRowRotatesWithSignedAnglesAndExplicitOrigins() {
        let expected: [(index: Int, r: Int32, rx: Int32, ry: Int32)] = [
            (31, 1500, 429, 422),  // 100 100  379  372    1500   429   422
            (32, 3000, 543, 440),  // 100 100  493  390    3000   543   440
            (33, -3000, 850, 440),  // 100 100  800  390 (-3000)   850   440
            (34, -1500, 964, 422),  // 100 100  914  372 (-1500)   964   422
        ]

        for key in expected {
            let actual = TemperLayout.keys[key.index]
            XCTAssertEqual(actual.r, key.r, "key \(key.index) rotation")
            XCTAssertEqual(actual.rx, key.rx, "key \(key.index) rotation origin x")
            XCTAssertEqual(actual.ry, key.ry, "key \(key.index) rotation origin y")
        }

        let rotated = TemperLayout.keys.enumerated()
            .filter { $0.element.r != 0 }
            .map(\.offset)
        XCTAssertEqual(rotated, [31, 32, 33, 34], "only the thumb fan rotates")

        // A negative angle surviving the parse is the whole point of the test
        // above; state it plainly so a sign flip cannot read as "still rotated".
        XCTAssertLessThan(TemperLayout.keys[33].r, 0)
        XCTAssertLessThan(TemperLayout.keys[34].r, 0)
    }

    /// Keys that are not rotated declare no origin (`0 0` in the dtsi), and the
    /// firmware gives every Temper key the same 1u × 1u footprint.
    func testUnrotatedKeysHaveNoOriginAndEveryKeyIsAUnitSquare() {
        for (index, key) in TemperLayout.keys.enumerated() {
            XCTAssertEqual(key.width, 100, "key \(index) width")
            XCTAssertEqual(key.height, 100, "key \(index) height")
            if key.r == 0 {
                XCTAssertEqual(key.rx, 0, "key \(index) unrotated but has rx")
                XCTAssertEqual(key.ry, 0, "key \(index) unrotated but has ry")
            }
        }
    }

    /// The bundled data is in the protocol's own `PhysicalLayout` shape, so it
    /// encodes and decodes like anything a keyboard reports.
    func testBundledLayoutRoundTripsAsAProtocolMessage() throws {
        let encoded = try TemperLayout.physicalLayout.serializedData()
        let decoded = try Zmk_Keymap_PhysicalLayout(serializedBytes: encoded)

        XCTAssertEqual(decoded.name, "Default Layout")
        XCTAssertEqual(decoded.keys.count, 36)
        XCTAssertEqual(decoded, TemperLayout.physicalLayout)
        XCTAssertEqual(decoded.keys[33].r, -3000)
    }
}
