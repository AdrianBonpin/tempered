import AppKit
import SwiftUI
import XCTest
@testable import Tempered

/// A behaviour choice's squares, measured where they would break: inside the sheet, at the
/// width the sheet gives them, with the words a firmware command actually carries.
///
/// The keycap layout test (`KeySelectorGridLayoutTests`) pins the same rule for the Key
/// Selector, and it holds here for the same reason: every square is the same size, so a label
/// that wrapped would make its row taller than the others and the column count the cursor's
/// arithmetic is built on would stop describing the screen. The words are different — this
/// grid holds `Disconnect` and `Bright +` rather than `A` and `VOL+` — so the *sheet's* width
/// and square minimum are different too, and both are pinned here.
///
/// Measured through `ChoiceGridSquare`'s own `onMeasure` seam, the way
/// `KeySelectorGridLayoutTests` measures a keycap.
@MainActor
final class BehaviourChoiceGridLayoutTests: XCTestCase {
    /// The sheet's own content width: 640 less the 18-point padding twice.
    private static let content = BehaviourChoiceGridMetrics.width - 36

    /// A width with room for anything a command can say: the reference a sheet width must
    /// agree with.
    private static let roomy: Double = 300

    /// Half a point, which is what "the same drawing" means for a line of text.
    private static let slack: Double = 0.5

    /// `ChoiceGridSquare`'s horizontal inset, so "the room the label has" is the square less
    /// this on both sides.
    private static let inset: Double = 3

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The longest words this app authors, the number a set it cannot know draws, and a
    /// couple of controls: these are the labels that would wrap first.
    private static let labels = ["Previous FX", "Disconnect", "Clear All", "Bright +", "On", "12"]

    /// The defect in one test: a label is the same one line tall in every square, wherever in
    /// the sheet's width range that square is, and it fits the room the square gives it.
    func testASquaresLabelIsOneLineTallAtEverySheetWidth() throws {
        let choice = Self.choice(labels: Self.labels)

        for option in choice.options {
            let reference = measure(option, side: Self.roomy).label.height
            XCTAssertGreaterThan(reference, 0, "`\(option.short)` drew no label at \(Self.roomy) points")
            XCTAssertLessThan(reference, 24, "one line of an 11-point label is not \(reference) points tall")

            var wrapped: [String] = []
            // The sheet's width, and the widths around it a narrower window or a different
            // column count could produce.
            for width in stride(from: 300.0, through: 900.0, by: 50.0) {
                let columns = BehaviourChoiceGridMetrics.columns(fitting: width)
                let side = BehaviourChoiceGridMetrics.squareSide(fitting: width, columns: columns)
                let measured = measure(option, side: side)

                XCTAssertEqual(measured.square.width, side, accuracy: Self.slack, "the square drew at the side computed for it")
                XCTAssertEqual(measured.square.height, measured.square.width, accuracy: Self.slack, "a square is square")

                // A label may shrink to fit; the rule is that it never grows a second line.
                if measured.label.height > reference + Self.slack {
                    wrapped.append("\(Int(width)): \(measured.label.height) tall")
                }
                let available = side - 2 * Self.inset
                XCTAssertLessThanOrEqual(
                    measured.label.width, available + 1,
                    "`\(option.short)`'s label is \(measured.label.width) points wide in the \(available) a \(side)-point square gives it"
                )
            }

            XCTAssertTrue(
                wrapped.isEmpty,
                """
                `\(option.short)` is \(reference) points tall in a \(Self.roomy)-point square and taller in \
                \(wrapped.count) of the sheet's widths — \(wrapped.joined(separator: ", ")) — a label that \
                grows when its square narrows has wrapped, which makes its row taller than the grid's others
                """
            )
        }
    }

    /// The sheet the grid actually draws: six squares of one size across its content width,
    /// each inside the key range this grid declares, and the whole sheet inside the smallest
    /// screen the app supports.
    func testTheSheetDrawsSixSquaresOfOneSizeWithinTheSmallestScreen() {
        let columns = BehaviourChoiceGridMetrics.columns(fitting: Self.content)
        let side = BehaviourChoiceGridMetrics.squareSide(fitting: Self.content, columns: columns)

        XCTAssertEqual(columns, 6, "604 points of content is six 96-point squares at the metric's own gap")
        XCTAssertGreaterThanOrEqual(side, BehaviourChoiceGridMetrics.minimumSquare)
        XCTAssertLessThanOrEqual(side, BehaviourChoiceGridMetrics.maximumSquare)

        // One row fits the width, gaps included: a grid, not a column that scrolls sideways.
        XCTAssertLessThanOrEqual(
            Double(columns) * side + Double(columns - 1) * ChoiceGridMetrics.gap,
            Self.content + Self.slack
        )

        // The longest word the app authors, at the side the sheet draws.
        let measured = measure(Self.choice(labels: Self.labels).options[1], side: side) // Disconnect
        XCTAssertLessThanOrEqual(
            measured.label.width, side - 2 * Self.inset + 1,
            "`Disconnect` does not fit the squares this sheet draws"
        )

    }

    /// The sheet is sized to the rows it draws: one row for a six-option set, three for
    /// `&rgb_ug`'s thirteen — and every size fits the smallest supported screen with room for
    /// the menu bar, the dock and the window's chrome.
    func testTheSheetIsAsTallAsItsRowsAndNoTallerThanTheScreen() {
        let columns = BehaviourChoiceGridMetrics.columns(fitting: Self.content)
        let side = BehaviourChoiceGridMetrics.squareSide(fitting: Self.content, columns: columns)

        func rows(_ count: Int) -> Int { Int((Double(count) / Double(columns)).rounded(.up)) }
        func gridHeight(_ count: Int) -> Double {
            let rows = Double(rows(count))
            return rows * side + max(0, rows - 1) * ChoiceGridMetrics.gap
        }

        // `&bt`'s six commands: one row, and the shortest sheet.
        let six = BehaviourChoiceGridMetrics.sheetSize(forOptionCount: 6)
        XCTAssertEqual(rows(6), 1)
        XCTAssertEqual(six.height, BehaviourChoiceGridMetrics.minimumHeight, "one row of squares does not fill a 520-point sheet")
        XCTAssertGreaterThanOrEqual(
            six.height,
            gridHeight(6) + BehaviourChoiceGridMetrics.chromeHeight,
            "the sheet leaves the grid its row and its own chrome"
        )

        // `&rgb_ug`'s thirteen: three rows, and a taller sheet to hold them.
        let thirteen = BehaviourChoiceGridMetrics.sheetSize(forOptionCount: 13)
        XCTAssertEqual(rows(13), 3)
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

    /// The square at `side`, laid out, and asked what it drew.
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
