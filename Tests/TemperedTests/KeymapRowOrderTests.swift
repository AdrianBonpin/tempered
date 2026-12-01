import XCTest
@testable import Tempered

/// The walking order quick-assign advances through, read from the Physical
/// Layout rather than from the key index.
///
/// The Temper's devicetree happens to declare its keys in row order, so these
/// tests would pass on `position + 1` too — which is exactly why one of them
/// declares the *same keyboard* out of order. A rule that survived only the
/// Temper's declaration order would fail that one.
final class KeymapRowOrderTests: XCTestCase {
    /// The Temper's own layout: 10 columns × 4 rows, the last row being the
    /// six-key thumb fan.
    private func temperGeometry() -> KeymapGeometry {
        KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init))
    }

    /// One 1u key, at `x`/`y` key units.
    private func key(_ x: Double, _ y: Double) -> Zmk_Keymap_KeyPhysicalAttrs {
        .with {
            $0.width = 100
            $0.height = 100
            $0.x = Int32(x * 100)
            $0.y = Int32(y * 100)
        }
    }

    // MARK: - The Temper

    func testTheTemperWalksRowByRowAcrossItsWholeLayout() {
        let order = KeymapRowOrder(temperGeometry())

        XCTAssertEqual(
            order.rows,
            [
                Array(0..<10),
                Array(10..<20),
                Array(20..<30),
                Array(30..<36),
            ],
            "three rows of ten, then the six-key thumb row"
        )
        XCTAssertEqual(order.positions, Array(0..<36))
        XCTAssertEqual(order.row(containing: 0), 0)
        XCTAssertEqual(order.row(containing: 9), 0)
        XCTAssertEqual(order.row(containing: 30), 3)
    }

    /// The boundaries are what auto-advance depends on: the last key of a row
    /// moves to the *first* key of the next row, and the thumb row continues from
    /// the last main row rather than restarting.
    func testTheWalkMovesToTheFirstKeyOfTheNextRow() {
        let order = KeymapRowOrder(temperGeometry())

        XCTAssertEqual(order.position(after: 0), 1)
        XCTAssertEqual(order.position(after: 9), 10, "the end of row 1 continues at the start of row 2")
        XCTAssertEqual(order.position(after: 19), 20)
        XCTAssertEqual(order.position(after: 29), 30, "the thumb row follows the last staggered row")
        XCTAssertEqual(order.position(after: 34), 35)
    }

    /// The walk stops at the end of the layout: no wrap, no invented key.
    func testTheWalkStopsAfterTheLastKey() {
        let order = KeymapRowOrder(temperGeometry())

        XCTAssertNil(order.position(after: 35), "the walk stops rather than wrapping to key 0")
        XCTAssertNil(order.position(after: 99), "a position the layout does not have has no successor")
    }

    /// The stagger is why the order cannot be read off y: row 1's outer keys sit
    /// as low as row 2's inner keys, so the derivation cannot be a y threshold.
    /// This pins the fact the rule is built on.
    func testTheRowsOverlapInHeightWhichIsWhyColumnsDecideTheRow() {
        let keycaps = temperGeometry().keycaps
        let rowOneOuter = keycaps[0].rect.midY
        let rowTwoInner = keycaps[12].rect.midY

        XCTAssertEqual(rowOneOuter, 1.56, accuracy: 0.001)
        XCTAssertEqual(rowTwoInner, 1.50, accuracy: 0.001)
        XCTAssertGreaterThan(
            rowOneOuter, rowTwoInner,
            "the same height holds keys of two different rows: only the column can separate them"
        )
    }

    // MARK: - The same keyboard declared out of order

    /// Two rows of three, declared column by column and bottom row first — the
    /// order a matrix transform might hand a client. The walk must still come out
    /// left to right, top row first.
    func testTheWalkIsDerivedFromGeometryNotFromDeclarationOrder() {
        // Declared order: (0,1) (0,0) (1,1) (1,0) (2,1) (2,0)
        let keys = [
            key(0, 1), key(0, 0),
            key(1, 1), key(1, 0),
            key(2, 1), key(2, 0),
        ]
        let order = KeymapRowOrder(KeymapGeometry(keys: keys.map(KeyPhysicalAttributes.init)))

        XCTAssertEqual(order.rows, [[1, 3, 5], [0, 2, 4]])
        XCTAssertEqual(order.positions, [1, 3, 5, 0, 2, 4])
        XCTAssertEqual(order.position(after: 5), 0, "the row ends at the right-hand key, then wraps to the next row's start")
    }

    // MARK: - Degenerate layouts

    func testASingleRowIsOneRowInXOrder() {
        let keys = [key(2, 0), key(0, 0), key(1, 0)]
        let order = KeymapRowOrder(KeymapGeometry(keys: keys.map(KeyPhysicalAttributes.init)))

        XCTAssertEqual(order.rows, [[1, 2, 0]])
        XCTAssertEqual(order.position(after: 0), nil)
    }

    func testAnEmptyLayoutHasNoOrder() {
        let order = KeymapRowOrder(KeymapGeometry(keys: []))

        XCTAssertTrue(order.rows.isEmpty)
        XCTAssertNil(order.position(after: 0))
        XCTAssertEqual(KeymapRowOrder.empty, order)
    }

    /// A key that shares no column with any other — a thumb fan offset from the
    /// main lattice — sorts into the last row, after everything stacked above it.
    func testKeysWithNoColumnOfTheirOwnFollowTheStackedRows() {
        let keys = [
            key(0, 0), key(1, 0),       // row 0
            key(0, 1), key(1, 1),       // row 1
            key(0.4, 2.1), key(1.4, 2.1), // a thumb pair, offset from both columns
        ]
        let order = KeymapRowOrder(KeymapGeometry(keys: keys.map(KeyPhysicalAttributes.init)))

        XCTAssertEqual(order.rows, [[0, 1], [2, 3], [4, 5]])
        XCTAssertEqual(order.position(after: 3), 4)
    }
}
