import AppKit
import SwiftUI
import XCTest
@testable import Tempered

/// A behaviour choice's squares, measured where they would break: inside the sheet, at the
/// width the sheet gives them, with the words a firmware command actually carries.
///
/// The owner's note, looking at a six-option set: *"six options in one row of wide rectangles,
/// and the labels overflow their squares"*. What was on screen was six 94-point squares in one
/// stretched row, each label shrunk to about eight points and touching the square's border, and a
/// band of empty panel under the row. The rules that replaced it, all measured here:
///
/// - **A word may take two lines** (`ChoiceGridSquare.labelLines`) instead of being squeezed onto
///   one: the label is never wider than the square's room, never taller than two lines, and never
///   set smaller than the micro size unless its longest *word* would not fit the room at all.
/// - **The columns balance against the set** (`BehaviourChoiceGridMetrics.columns(fitting:
///   optionCount:)`): six commands are three columns of two rows, thirteen are five, five and
///   three, and no set ends in a widow row.
/// - **The sheet is as tall as its rows**: the band under the grid was the sheet's fixed height,
///   and the height now follows the row count.
///
/// Measured through `ChoiceGridSquare`'s own `onMeasure` seam, the way `KeySelectorGridLayoutTests`
/// measures a keycap.
@MainActor
final class BehaviourChoiceGridLayoutTests: XCTestCase {
    /// The sheet's own content width: 640 less the 18-point padding twice.
    private static let content = BehaviourChoiceGridMetrics.width - 36

    /// A width with room for anything a command can say: the reference a sheet width must
    /// agree with.
    private static let roomy: Double = 300

    /// Half a point, which is what "the same drawing" means for a line of text.
    private static let slack: Double = 0.5

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The longest words this app authors, the number a set it cannot know draws, and a
    /// couple of controls: these are the labels that would wrap first.
    private static let labels = ["Previous FX", "Disconnect", "Clear All", "Bright +", "On", "12"]

    // MARK: - A label inside its square at every width

    /// The defect in one test: at every width the sheet can be, a label is inside its square —
    /// no wider than the room the square gives it, and never taller than the two lines it is
    /// allowed.
    func testALabelStaysInsideItsSquareAtEverySheetWidth() throws {
        let choice = Self.choice(labels: Self.labels)

        for option in choice.options {
            let oneLine = measure(option, side: Self.roomy).label.height
            XCTAssertGreaterThan(oneLine, 0, "`\(option.short)` drew no label at \(Self.roomy) points")
            XCTAssertLessThan(oneLine, 24, "one line of an 11-point label is not \(oneLine) points tall")

            var overflowing: [String] = []
            var tooTall: [String] = []

            // The sheet's width, and the widths around it a narrower window or a different
            // column count could produce.
            for width in stride(from: 300.0, through: 900.0, by: 50.0) {
                for optionCount in [choice.options.count] {
                    let columns = BehaviourChoiceGridMetrics.columns(
                        fitting: width,
                        optionCount: optionCount
                    )
                    let side = BehaviourChoiceGridMetrics.squareSide(fitting: width, columns: columns)
                    let measured = measure(option, side: side)

                    XCTAssertEqual(measured.square.width, side, accuracy: Self.slack, "the square drew at the side computed for it")
                    XCTAssertEqual(measured.square.height, measured.square.width, accuracy: Self.slack, "a square is square")

                    // The room the square gives its label, and the label's own width against it.
                    let available = side - 2 * ChoiceGridMetrics.inset
                    if measured.label.width > available + 1 {
                        overflowing.append("\(Int(width)): \(measured.label.width) of \(available)")
                    }
                    // Two lines is the allowance, and a third line would make the row taller than
                    // the side the sheet reserved for it — the one thing a square cannot absorb.
                    if measured.label.height > 2 * oneLine + 2 {
                        tooTall.append("\(Int(width)): \(measured.label.height) tall")
                    }
                }
            }

            XCTAssertTrue(
                overflowing.isEmpty,
                """
                `\(option.short)`'s label spills past its square at \(overflowing.count) widths — \
                \(overflowing.prefix(3).joined(separator: ", ")): a command name is wrapped onto a \
                second line rather than shrunk to a size nobody can read
                """
            )
            XCTAssertTrue(
                tooTall.isEmpty,
                """
                `\(option.short)` is \(oneLine) points a line and taller than two lines at \
                \(tooTall.count) widths — \(tooTall.prefix(3).joined(separator: ", ")): the row \
                would then be taller than the side the sheet sized it for
                """
            )
        }
    }

    /// The size a long word is set at is the micro size only when its longest word cannot fit the
    /// square's room at the caption size — never smaller for its own sake.
    func testALongWordTakesTheSmallerSizeOnlyWhenItHasTo() {
        // `Disconnect` is 10 characters: at the widest square it is set in the caption size.
        XCTAssertEqual(
            ChoiceGridSquare<BehaviourChoiceOption>.twoLineSize(for: "Disconnect", side: BehaviourChoiceGridMetrics.maximumSquare),
            TemperTypeScale.caption
        )
        // …and in a square squeezed below what a ten-letter word needs, it drops a step rather
        // than overflowing the square or being shrunk below legibility.
        XCTAssertEqual(
            ChoiceGridSquare<BehaviourChoiceOption>.twoLineSize(for: "Disconnect", side: 40),
            TemperTypeScale.micro
        )
        // A one-letter label never needs the smaller size.
        XCTAssertEqual(
            ChoiceGridSquare<BehaviourChoiceOption>.twoLineSize(for: "A", side: 92),
            TemperTypeScale.caption
        )
    }

    // MARK: - The grid's shape

    /// A set balances into a grid rather than a stretched row: six commands are three columns of
    /// two, thirteen are five-five-three, and no set ends in a widow — a last row holding fewer
    /// than half the columns is the shape that reads as a mistake.
    func testASetBalancesIntoAGridInsteadOfOneStretchedRow() {
        let expected: [Int: Int] = [
            5: 3,   // 3 + 2
            6: 3,   // 3 + 3 — `&bt`'s six commands, the owner's screenshot
            7: 4,   // 4 + 3
            8: 4,   // 4 + 4
            10: 5,  // 5 + 5
            12: 4,  // 4 + 4 + 4
            13: 5,  // 5 + 5 + 3 — `&rgb_ug`'s thirteen commands
        ]

        for (count, columns) in expected.sorted(by: { $0.key < $1.key }) {
            let measured = BehaviourChoiceGridMetrics.columns(
                fitting: Self.content,
                optionCount: count
            )
            XCTAssertEqual(measured, columns, "\(count) options are drawn in \(columns) columns")

            // The rule's two promises, for the count it is applied to.
            let rows = BehaviourChoiceGridMetrics.rowCount(forOptionCount: count, columns: measured)
            XCTAssertGreaterThanOrEqual(rows, 2, "\(count) options are not one stretched row")
            let lastRow = count - (rows - 1) * measured
            XCTAssertGreaterThanOrEqual(
                Double(lastRow) * 2,
                Double(measured),
                "\(count) options in \(measured) columns leave the last row \(lastRow) wide — a widow"
            )
        }

        // Six options in one row is exactly what the owner saw, and what the rule refuses.
        XCTAssertNotEqual(BehaviourChoiceGridMetrics.columns(fitting: Self.content, optionCount: 6), 6)
    }

    /// The sheet the grid actually draws: squares of one size, inside the metric's range, one row
    /// fitting the width it is given — and the grid centred in the sheet when it balances into
    /// fewer columns than the width allows.
    func testTheSheetDrawsSquaresOfOneSizeWithinTheSmallestScreen() {
        let count = 6
        let columns = BehaviourChoiceGridMetrics.columns(fitting: Self.content, optionCount: count)
        let side = BehaviourChoiceGridMetrics.squareSide(fitting: Self.content, columns: columns)

        XCTAssertEqual(columns, 3)
        XCTAssertGreaterThanOrEqual(side, BehaviourChoiceGridMetrics.minimumSquare)
        XCTAssertLessThanOrEqual(side, BehaviourChoiceGridMetrics.maximumSquare)

        // One row fits the width, gaps included: a grid, not a column that scrolls sideways.
        XCTAssertLessThanOrEqual(
            Double(columns) * side + Double(columns - 1) * ChoiceGridMetrics.gap,
            Self.content + Self.slack
        )

        // A balanced grid is narrower than the sheet's content: it is drawn centred in it, which
        // is the fix for "wide rectangles stretched across the row".
        XCTAssertLessThan(
            Double(columns) * side + Double(columns - 1) * ChoiceGridMetrics.gap,
            Self.content,
            "three squares do not fill 604 points, so the grid is centred rather than stretched"
        )

        // The longest word the app authors, at the side the sheet draws.
        let measured = measure(Self.choice(labels: Self.labels).options[1], side: side) // Disconnect
        XCTAssertLessThanOrEqual(
            measured.label.width, side - 2 * ChoiceGridMetrics.inset + 1,
            "`Disconnect` does not fit the squares this sheet draws"
        )
    }

    /// The sheet is sized to the rows it draws: two rows for a six-option set, three for
    /// `&rgb_ug`'s thirteen — and every size fits the smallest supported screen with room for
    /// the menu bar, the dock and the window's chrome. The band of empty panel under the grid
    /// was a *fixed* sheet height, so the height is asserted as the content it holds.
    func testTheSheetIsAsTallAsItsRowsAndNoTallerThanTheScreen() {
        func gridHeight(_ count: Int) -> Double {
            let columns = BehaviourChoiceGridMetrics.columns(fitting: Self.content, optionCount: count)
            let side = BehaviourChoiceGridMetrics.squareSide(fitting: Self.content, columns: columns)
            let rows = Double(BehaviourChoiceGridMetrics.rowCount(forOptionCount: count, columns: columns))
            return rows * side + max(0, rows - 1) * ChoiceGridMetrics.gap
        }

        // `&bt`'s six commands: two rows rather than the fixed one-row sheet.
        let six = BehaviourChoiceGridMetrics.sheetSize(forOptionCount: 6)
        XCTAssertEqual(BehaviourChoiceGridMetrics.rowCount(forOptionCount: 6, columns: 3), 2)
        XCTAssertGreaterThanOrEqual(
            six.height,
            gridHeight(6) + BehaviourChoiceGridMetrics.chromeHeight,
            "the sheet leaves the grid its rows and its own chrome"
        )
        XCTAssertLessThanOrEqual(
            six.height,
            gridHeight(6) + BehaviourChoiceGridMetrics.chromeHeight + 8,
            "the sheet is the grid and its chrome, and the band the owner saw under the grid is gone"
        )

        // `&rgb_ug`'s thirteen: three rows, and a taller sheet to hold them.
        let thirteen = BehaviourChoiceGridMetrics.sheetSize(forOptionCount: 13)
        XCTAssertEqual(BehaviourChoiceGridMetrics.rowCount(forOptionCount: 13, columns: 5), 3)
        XCTAssertGreaterThan(thirteen.height, six.height)
        XCTAssertGreaterThanOrEqual(
            thirteen.height,
            gridHeight(13) + BehaviourChoiceGridMetrics.chromeHeight,
            "thirteen commands' three rows plus the sheet's own chrome"
        )

        for count in [0, 1, 5, 6, 7, 13, 40] {
            let sheet = BehaviourChoiceGridMetrics.sheetSize(forOptionCount: count)
            XCTAssertEqual(sheet.width, BehaviourChoiceGridMetrics.width, "one width, whatever the set")
            XCTAssertGreaterThanOrEqual(sheet.height, BehaviourChoiceGridMetrics.minimumHeight)
            XCTAssertLessThanOrEqual(sheet.height, BehaviourChoiceGridMetrics.maximumHeight, "a long set scrolls rather than growing the sheet")
            XCTAssertLessThanOrEqual(
                sheet.width,
                BehaviourChoiceGridMetrics.smallestScreen.width - BehaviourChoiceGridMetrics.screenMargin
            )
            XCTAssertLessThanOrEqual(
                sheet.height,
                BehaviourChoiceGridMetrics.smallestScreen.height - BehaviourChoiceGridMetrics.screenMargin
            )
        }
    }

    // MARK: - Measuring the real square

    /// A choice whose options are drawn as `labels`, as squares — the words come from the
    /// device for these, because that is what a labelled key sits on and what the measuring
    /// is about (a square has to hold the longest name a keyboard really sends).
    private static func choice(labels: [String]) -> BehaviourChoice {
        let options = labels.enumerated().map { index, label in
            BehaviourChoiceOption(
                value: UInt32(index),
                deviceName: label,
                behaviourName: "Synthetic Widget",
                authored: BehaviourChoiceNotes.Option(label: label, note: "what this option does")
            )
        }
        return BehaviourChoice(behaviourName: "Synthetic Widget", parameterName: "Mode", options: options)
    }

    /// The square at `side`, laid out, and asked what it drew — as the sheet draws one, with the
    /// two lines a word is allowed.
    private func measure(_ option: BehaviourChoiceOption, side: Double) -> ChoiceGridSquareMeasurement {
        var measured = ChoiceGridSquareMeasurement(square: .zero, label: .zero)
        let host = NSHostingView(
            rootView: ChoiceGridSquare(
                item: option,
                side: side,
                parameterName: "Mode",
                isCurrent: false,
                isCursor: false,
                isHovered: false,
                identifier: "test.option.\(option.value)",
                labelLines: 2,
                action: {},
                onMeasure: { measured = $0 }
            )
            .temperTheme()
        )
        host.frame = NSRect(origin: .zero, size: CGSize(width: side, height: side))

        // A host lays out synchronously, but these values are reported from inside a geometry
        // pass, which is one step behind: lay out, let the run loop deliver that pass, lay out
        // again so a size that changed is reported at its settled value.
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        return measured
    }
}
