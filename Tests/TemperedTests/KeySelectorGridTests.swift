import XCTest
@testable import Tempered

/// The Key Selector's grid as a value: the layout of its squares, where the cursor moves
/// through them, and the numbers the sheet picks its size and its squares from.
///
/// The list this replaced was one column of 300-odd rows; the grid is the same catalogue
/// arranged into rows of keycap squares under the catalogue's own headings. Two things are
/// pinned here, both of them model logic, because a grid's arithmetic is exactly what a
/// window is not needed to check:
///
/// - **The grid is the list arranged**, not a different offering: same rows, same order,
///   same groups, chunked into rows of the column count and nothing dropped.
/// - **The cursor moves where it looks like it moves**: ↓ is the square below, ←/→ are
///   reading order, a short row (a group's last) hands the cursor its last square, and the
///   ends hold rather than wrapping.
///
/// What the line under the grid *says* is `KeycodeNotesTests`, and the square's drawing —
/// that its label is one line tall at the sheet's width — is `KeySelectorGridLayoutTests`.
final class KeySelectorGridTests: XCTestCase {
    private static let temperKeycode = BehaviourParameterEditor.hidUsage(
        keyboardMax: 0xE7,
        consumerMax: 0x29C
    )

    /// A keyboard that takes the whole catalogue, spelled with a page — what a real
    /// firmware writes, and the only spelling that can name a keypad key (`0x700CD`) as
    /// itself.
    private static let everything = BehaviourParameterEditor.hidUsage(
        keyboardMax: UInt32.max,
        consumerMax: UInt32.max
    )

    private static func model(
        _ editor: BehaviourParameterEditor = everything,
        usageEncoding: HIDUsageEncoding = .pagePrefixed,
        display: ModifierDisplay = .text
    ) -> KeySelectorModel {
        KeySelectorModel(editor: editor, usageEncoding: usageEncoding, modifierDisplay: display)
    }

    /// One square, built the way the model builds them: the catalogue row, and the value a
    /// pick writes.
    private static func option(_ usage: UInt32, display: ModifierDisplay = .text) -> KeySelectorOption {
        KeySelectorOption(
            entry: KeycodeCatalogue.entry(for: usage)!,
            value: usage,
            display: display
        )
    }

    // MARK: - The grid is the list, arranged

    /// Every offered keycode is a square, in the catalogue's order, under the catalogue's
    /// headings — and the rows are the options chunked, with nothing dropped between them.
    func testTheGridIsTheListArrangedIntoRowsOfSquares() {
        let model = Self.model()
        let grid = KeySelectorGrid(sections: model.sections, columns: 12)

        XCTAssertEqual(grid.columns, 12)
        // The grid reads in the catalogue's *group* order, which is the order the list drew
        // its headings in — the offering itself (`matches`) is in value order, so the two are
        // the same set of squares in the order the sheet shows them.
        XCTAssertEqual(grid.options.map(\.value), model.sections.flatMap(\.options).map(\.value))
        XCTAssertEqual(Set(grid.options.map(\.value)), Set(model.matches.map(\.value)), "every match is a square")
        XCTAssertEqual(grid.options.count, model.matches.count, "and nothing else is")
        XCTAssertEqual(grid.sections.map(\.group), KeycodeCatalogue.Group.allCases, "under the catalogue's headings")

        for (section, modelSection) in zip(grid.sections, model.sections) {
            XCTAssertEqual(section.title, modelSection.title)
            XCTAssertEqual(section.options.map(\.value), modelSection.options.map(\.value))
            XCTAssertFalse(section.rows.isEmpty, "\(section.title) has rows to draw")
            for row in section.rows {
                XCTAssertFalse(row.options.isEmpty, "an empty row is a gap in the grid")
                XCTAssertLessThanOrEqual(row.options.count, 12, "no row is wider than the columns it is drawn in")
            }
            XCTAssertEqual(section.rows.dropLast().map(\.options.count).allSatisfy { $0 == 12 }, true,
                           "only a group's last row can be short")
        }

        // The letters are the first heading and the first thing a person sees: 26 of them,
        // which at twelve across is two full rows and a short one.
        XCTAssertEqual(grid.sections[0].group, .letters)
        XCTAssertEqual(grid.sections[0].rows.map(\.options.count), [12, 12, 2])
    }

    /// The completeness rule the list had still holds in the grid: every catalogue keycode
    /// the keyboard will take is a square, and the three page-0x01 power keys are not —
    /// 370 of 373.
    func testTheGridOffersTheCataloguesEveryWritableKeycode() {
        let grid = KeySelectorGrid(sections: Self.model().sections, columns: 12)

        let refusedPage: Set<UInt32> = [0x10081, 0x10082, 0x10083]
        let expected = KeycodeCatalogue.entries.filter { !refusedPage.contains($0.usage) }
        XCTAssertEqual(expected.count, 370)

        XCTAssertEqual(grid.options.count, 370, "370 squares, not a grid that quietly offers a different set")
        XCTAssertEqual(Set(grid.options.map(\.usage)), Set(expected.map(\.usage)))
        XCTAssertEqual(Set(grid.options.map(\.value)).count, 370, "and no value offered twice")
        XCTAssertFalse(grid.options.contains { $0.group == .power && $0.usage == 0x10081 })
    }

    /// A search narrows the grid the way it narrowed the list, and a group with nothing
    /// left to show disappears rather than leaving a heading over an empty row.
    func testASearchFiltersTheSquaresAndDropsTheEmptyHeadings() {
        var model = Self.model()
        model.setQuery("cmd")

        let filtered = KeySelectorGrid(sections: model.sections, columns: 12)
        XCTAssertEqual(filtered.sections.map(\.group), [.modifiers], "`cmd` is filed under Modifiers and nowhere else")
        XCTAssertEqual(filtered.options.map(\.value), [0x700E3, 0x700E7])
        XCTAssertEqual(filtered.rows.count, 1, "two squares, one row")

        model.setQuery("zzz")
        let empty = KeySelectorGrid(sections: model.sections, columns: 12)
        XCTAssertTrue(empty.sections.isEmpty)
        XCTAssertTrue(empty.options.isEmpty)
        XCTAssertNil(empty.value(moving: .down, from: nil), "an empty grid has nowhere for the cursor to land")
    }

    // MARK: - The cursor

    /// The cursor moves where it looks like it moves, and the ends hold.
    ///
    /// The grid below is authored so every case is visible: ten letters (rows of 4, 4 and
    /// 2) and four digits (one row of 4), which is what a group's short last row does to
    /// the square *below* a square in the fourth column.
    func testTheCursorMovesOneRowAtATimeAndHoldsAtTheEnds() throws {
        let letters = (0x70004...0x7000D).map { Self.option($0) } // A…J
        let digits = (0x7001E...0x70021).map { Self.option($0) } // 1…4
        let grid = KeySelectorGrid(
            sections: [
                KeySelectorSection(group: .letters, options: letters),
                KeySelectorSection(group: .digits, options: digits),
            ],
            columns: 4
        )
        XCTAssertEqual(grid.rows.map { $0.map(\.short) }, [["A", "B", "C", "D"], ["E", "F", "G", "H"], ["I", "J"], ["1", "2", "3", "4"]])

        // The first arrow key lands somewhere visible rather than nowhere.
        XCTAssertEqual(grid.value(moving: .down, from: nil), 0x70004, "↓ from nowhere is the first square")
        XCTAssertEqual(grid.value(moving: .right, from: nil), 0x70004)
        XCTAssertEqual(grid.value(moving: .up, from: nil), 0x70021, "↑ from nowhere is the last")
        XCTAssertEqual(grid.value(moving: .left, from: nil), 0x70021)

        // ↓ is the square below, in the same column — across a heading, and across a short row.
        XCTAssertEqual(grid.value(moving: .down, from: 0x70004), 0x70008, "A → E")
        XCTAssertEqual(grid.value(moving: .down, from: 0x70007), 0x7000B, "D → H")
        XCTAssertEqual(grid.value(moving: .down, from: 0x70008), 0x7000C, "E → I")
        XCTAssertEqual(grid.value(moving: .down, from: 0x7000C), 0x7001E, "I → 1: the next heading's first square")
        XCTAssertEqual(grid.value(moving: .down, from: 0x7000D), 0x7001F, "J → 2, across the heading")

        // A row with no square in the cursor's column hands over its last one, which is the
        // square below and to the left: H (fourth column) → J (second and last).
        XCTAssertEqual(grid.value(moving: .down, from: 0x7000B), 0x7000D, "H → J")

        // ←/→ are reading order, so they cross a heading the way reading does.
        XCTAssertEqual(grid.value(moving: .right, from: 0x70004), 0x70005, "A → B")
        XCTAssertEqual(grid.value(moving: .right, from: 0x70007), 0x70008, "D → E")
        XCTAssertEqual(grid.value(moving: .left, from: 0x70008), 0x70007, "E → D")
        XCTAssertEqual(grid.value(moving: .right, from: 0x7000C), 0x7000D, "I → J")
        XCTAssertEqual(grid.value(moving: .right, from: 0x7000D), 0x7001E, "J → 1, across the heading")
        XCTAssertEqual(grid.value(moving: .left, from: 0x7001E), 0x7000D, "1 → J")

        // The ends hold rather than wrapping: a cursor that teleported would pick the wrong
        // key for anyone holding the arrow down.
        XCTAssertEqual(grid.value(moving: .up, from: 0x70004), 0x70004, "↑ on the top row stays")
        XCTAssertEqual(grid.value(moving: .down, from: 0x70021), 0x70021, "↓ on the bottom row stays")
        XCTAssertEqual(grid.value(moving: .left, from: 0x70004), 0x70004, "← on the first square stays")
        XCTAssertEqual(grid.value(moving: .right, from: 0x70021), 0x70021, "→ on the last square stays")
    }

    /// The real grid, walked a row at a time: ↓ from the first square of each row lands on
    /// the first square of the next, so a person holding ↓ reads the catalogue down its
    /// left-hand column and never skips a group.
    func testDownWalksEveryRowOfTheRealGrid() throws {
        let model = Self.model(Self.temperKeycode, usageEncoding: .bare)
        let grid = KeySelectorGrid(sections: model.sections, columns: 10)
        let rows = grid.rows

        var visited: [UInt32] = [try XCTUnwrap(grid.value(moving: .down, from: nil))]
        while let next = grid.value(moving: .down, from: visited.last), next != visited.last {
            visited.append(next)
        }
        XCTAssertEqual(visited, rows.map { $0[0].value }, "↓ visits each row's first square, in order")
        XCTAssertEqual(visited.count, rows.count)
    }

    // MARK: - The sheet's own numbers

    /// A square is a key: at the sheet's width the grid fits squares between 56 and 72
    /// points, and the side the view draws is the side the label is measured at.
    func testTheSquaresLandInsideAKeysSizeAtEveryWidth() {
        for width in stride(from: 250.0, through: 980.0, by: 10.0) {
            let columns = KeySelectorGridMetrics.columns(fitting: width)
            let side = KeySelectorGridMetrics.squareSide(fitting: width, columns: columns)
            XCTAssertGreaterThanOrEqual(columns, 1)
            XCTAssertGreaterThanOrEqual(side, KeySelectorGridMetrics.minimumSquare, "a \(width)-point grid's square is \(side)")
            XCTAssertLessThanOrEqual(side, KeySelectorGridMetrics.maximumSquare, "a \(width)-point grid's square is \(side)")
        }

        // The List sheet's own content width: 820 less the sheet's 18-point padding twice.
        let content = KeySelectorGridMetrics.sheetSize(for: .list).width - 36
        XCTAssertEqual(KeySelectorGridMetrics.columns(fitting: content), 12)
        XCTAssertEqual(KeySelectorGridMetrics.squareSide(fitting: content, columns: 12), 59.833, accuracy: 0.01)
    }

    /// The sheet is a picker, not a popover — and it still fits the smallest screen the app
    /// supports, with room for the menu bar, the dock and the window's chrome.
    ///
    /// The Keyboard sheet's height is no longer a constant: it is what the board needs at the
    /// sheet's width (`testTheKeyboardSheetIsSizedToTheBoardItDraws` in
    /// `KeySelectorBoardMetricsTests` pins that), so only its width is fixed here.
    func testBothSheetsAreBigEnoughToPickFromAndSmallEnoughToFitTheScreen() {
        let list = KeySelectorGridMetrics.sheetSize(for: .list)
        let keyboard = KeySelectorGridMetrics.sheetSize(for: .keyboard)

        XCTAssertEqual(list, CGSize(width: 820, height: 620))
        XCTAssertEqual(keyboard.width, KeySelectorGridMetrics.keyboardWidth)

        for size in [list, keyboard] {
            XCTAssertLessThanOrEqual(
                size.width,
                KeySelectorGridMetrics.smallestScreen.width - KeySelectorGridMetrics.screenMargin
            )
            XCTAssertLessThanOrEqual(
                size.height,
                KeySelectorGridMetrics.smallestScreen.height - KeySelectorGridMetrics.screenMargin
            )
            XCTAssertGreaterThan(size.width, 560, "the sheet it replaced was 560 wide, and the grid needs the room")
        }
        XCTAssertGreaterThan(keyboard.width, list.width, "the drawn board is the wider of the two")
    }
}
