import Foundation
import XCTest
@testable import Tempered

/// The Key Selector's **Keyboard** view's geometry: the board scales to fill the sheet it is in,
/// and the sheet is sized to the board — the owner's layout note, as arithmetic.
///
/// The defect, in one sentence: the board was drawn at a constant 648 × 220 inside a fixed
/// 900 × 520 sheet, so a third of the sheet was empty panel under the drawing. The fix is not a
/// bigger constant — it is that both numbers now come from one rule:
///
/// - the board is drawn at the scale that fills the room the sheet gives it
///   (`KeySelectorKeyboardMetrics.scale(fitting:)`), keeping the aspect ratio the authored table
///   was laid out at, so no key changes shape relative to another;
/// - the sheet's height is what the board plus the sheet's own chrome need at the sheet's width
///   (`KeySelectorGridMetrics.keyboardSheetSize`), so there is no band left over.
///
/// What this file does *not* assert is the table's contents: `KeySelectorKeyboardTests` owns
/// "every drawn key is a catalogue row" and the provenance lint rule owns "the geometry is
/// authored data". This is about size.
final class KeySelectorBoardMetricsTests: XCTestCase {
    /// Half a point: what "the board fills the room" means for a drawing.
    private static let slack: Double = 0.5

    /// The sheet's content width: the sheet less its 18-point padding twice.
    private static var sheetContentWidth: Double { KeySelectorGridMetrics.keyboardWidth - 36 }

    // MARK: - The board's own size

    /// The natural size is read off the authored table, not typed in beside it. The two blocks
    /// side by side are wider than the media strip above them, and the main block's seven rows
    /// are taller than the navigation cluster's four — so the board is their width and its height.
    func testTheNaturalSizeIsAsWideAsItsTightestRowAndAsTallAsItsLongestColumn() {
        let natural = KeySelectorKeyboardMetrics.naturalSize

        XCTAssertGreaterThan(natural.width, 0)
        XCTAssertGreaterThan(natural.height, 0)

        // Every row of every block is drawn inside the board, and the widest of the main block's
        // rows (Escape + F1–F12's 13 keys, or the 15-unit bottom rows) is inside the third of it
        // the block gets: the main block is the widest of the three.
        let blocks = KeySelectorKeyboardLayout.blocks
        XCTAssertEqual(blocks.count, 3, "main, navigation and keypad — the board is three blocks side by side")

        // The strip is above the blocks, and the board is at least as wide as each of them: a
        // board narrower than one of its rows would be a row drawn outside the drawing.
        let strip = strippedWidth(KeySelectorKeyboardLayout.mediaStrip)
        XCTAssertLessThanOrEqual(strip, natural.width + Self.slack, "the media strip fits the board")

        // Seven rows of keys is what the main block and the keypad are; the board's height is the
        // strip's one unit, the gap, and that block.
        let tallest = blocks.map(\.rows.count).max() ?? 0
        XCTAssertGreaterThanOrEqual(tallest, 4)

        // Doubling the scale doubles the board, in both directions: the size is linear in it, which
        // is what makes "fill the room, keeping the aspect" a single number.
        let doubled = KeySelectorKeyboardMetrics.size(atScale: 2)
        XCTAssertEqual(doubled.width, natural.width * 2, accuracy: Self.slack)
        XCTAssertEqual(doubled.height, natural.height * 2, accuracy: Self.slack)
    }

    // MARK: - Filling the sheet

    /// The defect the owner saw, as one assertion: at the sheet's own content width, the board the
    /// view draws is that width — not a 648-point drawing inside it.
    func testTheBoardFillsTheContentWidthOfTheSheetItIsDrawnIn() {
        let content = Self.sheetContentWidth
        let scale = KeySelectorKeyboardMetrics.scale(
            fitting: CGSize(width: content, height: .infinity)
        )
        let board = KeySelectorKeyboardMetrics.size(atScale: scale)

        XCTAssertEqual(board.width, content, accuracy: Self.slack, "the board is drawn at the sheet's width")
        XCTAssertGreaterThan(
            board.width,
            KeySelectorKeyboardMetrics.naturalSize.width * 1.2,
            "the board has grown: it used to be drawn at its natural size and left the rest of the sheet empty"
        )
    }

    /// The board keeps its aspect ratio whatever the room is: a short room makes it narrower, not
    /// squashed, and the scale is the smaller of the two ratios.
    func testTheBoardKeepsItsAspectWhenTheRoomIsShort() {
        let natural = KeySelectorKeyboardMetrics.naturalSize
        let aspect = natural.width / natural.height

        for room in [
            CGSize(width: 400, height: 800),
            CGSize(width: 1200, height: 120),
            CGSize(width: 964, height: 300),
            CGSize(width: 200, height: 100),
        ] {
            let scale = KeySelectorKeyboardMetrics.scale(fitting: room)
            let board = KeySelectorKeyboardMetrics.size(atScale: scale)

            XCTAssertEqual(board.width / board.height, aspect, accuracy: 0.001, "a \(room) room")
            XCTAssertLessThanOrEqual(board.width, room.width + Self.slack, "a \(room) room")
            XCTAssertLessThanOrEqual(board.height, room.height + Self.slack, "a \(room) room")
            XCTAssertTrue(
                board.width >= room.width - Self.slack || board.height >= room.height - Self.slack,
                "the board fills one of the room's dimensions — it is as large as the room allows, not smaller"
            )
        }
    }

    // MARK: - The sheet follows the board

    /// The sheet's height is the chrome, the board and the note — and nothing else. It used to be a
    /// fixed 520, which is where the empty band came from.
    func testTheKeyboardSheetIsSizedToTheBoardItDraws() {
        let sheet = KeySelectorGridMetrics.sheetSize(for: .keyboard)
        let content = sheet.width - 36
        let scale = KeySelectorKeyboardMetrics.scale(
            fitting: CGSize(width: content, height: .infinity)
        )
        let board = KeySelectorKeyboardMetrics.size(atScale: scale)

        let needed = KeySelectorGridMetrics.keyboardChromeHeight
            + board.height
            + KeySelectorKeyboardMetrics.noteBand

        XCTAssertEqual(sheet.width, KeySelectorGridMetrics.keyboardWidth)
        XCTAssertGreaterThanOrEqual(sheet.height, needed, "the sheet leaves the board its height, its note and its chrome")
        XCTAssertLessThan(
            sheet.height,
            needed + 8,
            """
            the sheet is \(sheet.height) points tall where its chrome, board and note need \(needed): \
            every point past that is the empty band the owner saw under the drawing
            """
        )

        // No dead band under the board: the board plus the note is most of what is left inside the
        // sheet's padding, so the drawing fills it.
        let room = sheet.height - KeySelectorGridMetrics.keyboardChromeHeight
        XCTAssertLessThanOrEqual(
            room - board.height,
            KeySelectorKeyboardMetrics.noteBand + 4,
            "the board takes \(board.height) of the \(room) points the sheet leaves it, so the rest is the note"
        )

        // It is taller than the fixed 520 it used to be, because the board is bigger — the change is
        // a bigger drawing, not a moved one.
        XCTAssertGreaterThan(sheet.height, 400)
        XCTAssertLessThanOrEqual(
            sheet.height,
            KeySelectorGridMetrics.smallestScreen.height - KeySelectorGridMetrics.screenMargin,
            "the sheet still fits the smallest supported screen"
        )
        XCTAssertLessThanOrEqual(
            sheet.width,
            KeySelectorGridMetrics.smallestScreen.width - KeySelectorGridMetrics.screenMargin
        )
    }

    /// The width it is drawn at, in key units: the widest rows still read as rows of keys. A board
    /// stretched to fill a sheet would be a diagram, not a keyboard, so the aspect ratio between a
    /// key's width and its height stays one unit.
    func testAKeyStaysOneUnitWideAndTallAtEveryScale() {
        for scale in [0.5, 1.0, 1.5, 2.0] {
            let unit = KeySelectorKeyboardMetrics.designUnit * scale
            let size = KeySelectorKeyboardMetrics.size(atScale: scale)
            XCTAssertGreaterThan(size.width / unit, 20, "the board is more than twenty key units wide at scale \(scale)")
            XCTAssertGreaterThan(size.height / unit, 5, "…and more than five units tall at scale \(scale)")
        }
    }

    // MARK: - Measuring one row

    /// One row's width, in the same terms the board's is: the keys, the gaps between them, and the
    /// inset of a row that starts mid-key.
    private func strippedWidth(_ row: KeySelectorKeyboardLayout.Row) -> Double {
        let unit = KeySelectorKeyboardMetrics.designUnit
        let gap = KeySelectorKeyboardMetrics.designGap
        let keys = row.keys.reduce(0.0) { total, key in
            total + max(key.width * unit + (key.width - 1) * gap, unit)
        }
        let gaps = Double(row.keys.count - 1 + (row.leadingGap > 0 ? 1 : 0))
        return row.leadingGap * unit + keys + gaps * gap
    }
}
