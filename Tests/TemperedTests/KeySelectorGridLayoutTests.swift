import AppKit
import SwiftUI
import XCTest
@testable import Tempered

/// A Key Selector square's label, measured where it would break: inside the grid, at the
/// width the sheet gives a square.
///
/// The grid replaced a single-column list, and a keycap is not a row: every square is the
/// same size, so a label that wrapped would be **taller than its neighbours** — the square
/// would grow, its row would grow, and the column count the cursor's arithmetic is built on
/// would no longer describe what is on screen. `ChoiceGridSquare` draws its label with
/// `.lineLimit(1)`, and this file is what keeps that true: the same square is measured across
/// every width the sheet can give it, and its label's height must not move from the height it
/// has with room to spare.
///
/// Both halves of the defect are pinned:
///
/// - **The label stays one line tall** at every width, which is the no-wrap rule.
/// - **The square stays a square** — the side the grid computes is the side the square draws,
///   which is what makes "one line" and "one square" the same measurement.
///
/// Measured through `ChoiceGridSquare`'s own `onMeasure` seam, the way
/// `ProfileRowLayoutTests` measures a Profile row and `KeyboardTestLayoutTests` measures the
/// Keyboard Test's panes: a hosted SwiftUI view cannot be asked where it put its own label.
@MainActor
final class KeySelectorGridLayoutTests: XCTestCase {
    /// Every width the grid can be given: the List sheet's own content width is 784 (820 less
    /// the 18-point padding twice), and the sweep covers the widths around it a narrow sheet
    /// could produce — including both ends of it, where the column count changes.
    ///
    /// A sample rather than every ten points: each measurement costs a run-loop pass, and the
    /// widths between these agree with the ones beside them because the square's side is a
    /// continuous function of the width (`KeySelectorGridMetrics`).
    private static let widths: [Double] = [560, 620, 700, 784, 860, 920, 980]

    /// A width with room for anything a keycap can say: the reference a sheet width must
    /// agree with.
    private static let roomy: Double = 400

    /// Half a point, which is what "the same drawing" means for a line of text.
    private static let slack: Double = 0.5

    /// `KeySelectorSquare`'s horizontal inset, so "the room the label has" is the square
    /// less this on both sides.
    private static let inset: Double = 3

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The defect in one test: a label is the same one line tall in every square, wherever in
    /// the sheet's width range that square is.
    func testASquaresLabelIsOneLineTallAtEverySheetWidth() throws {
        // The longest short spellings in the catalogue, and two short ones as controls: these
        // are the labels that would wrap first, and the ones a shared test must not miss.
        let shorts = ["Play/Pause", "MENU PICK", "IA ACCEPT", "DOCUMENTS", "A"]

        for short in shorts {
            let option = try XCTUnwrap(
                Self.option(short),
                "the catalogue has no `\(short)` to measure, so this sweep would prove nothing"
            )
            let reference = measure(option, side: Self.roomy).label.height
            XCTAssertGreaterThan(reference, 0, "`\(short)` drew no label at \(Self.roomy) points")
            XCTAssertLessThan(reference, 24, "one line of an 11-point label is not \(reference) points tall")

            var wrapped: [String] = []
            for width in Self.widths {
                let columns = KeySelectorGridMetrics.columns(fitting: width)
                let side = KeySelectorGridMetrics.squareSide(fitting: width, columns: columns)
                let measured = measure(option, side: side)

                XCTAssertEqual(
                    measured.square.width, side, accuracy: Self.slack,
                    "the square drew \(measured.square.width) points wide where the grid computed \(side) at \(width) points"
                )
                XCTAssertEqual(measured.square.height, measured.square.width, accuracy: Self.slack, "a keycap is a square")

                // A label may *shrink* to fit its square (`minimumScaleFactor`), and a smaller
                // font is a shorter line — so the rule is "never taller than one line at the
                // label's full size", which a second line breaks whichever way it is drawn.
                if measured.label.height > reference + Self.slack {
                    wrapped.append("\(Int(width)): \(measured.label.height) tall")
                }
                // The label's own width, against the room it has inside the square's three
                // points of inset a side. `minimumScaleFactor` quantises the scale it picks,
                // so the text may use up to a point of the inset: any more and the label is
                // being truncated rather than shrunk, which loses a character of a keycode's
                // name.
                let available = side - 2 * Self.inset
                XCTAssertLessThanOrEqual(
                    measured.label.width, available + 1,
                    "`\(short)`'s label is \(measured.label.width) points wide in the \(available) a \(side)-point square gives it"
                )
            }

            XCTAssertTrue(
                wrapped.isEmpty,
                """
                `\(short)` is \(reference) points tall in a \(Self.roomy)-point square and taller in \
                \(wrapped.count) of the sheet's widths — \(wrapped.joined(separator: ", ")) — a label that \
                grows when its square narrows has wrapped onto a second line, which makes its row taller \
                than the grid's other rows
                """
            )
        }
    }

    /// The square the sheet actually draws: its own width, and the label inside it.
    func testTheListsSheetDrawsTwelveSquaresOfOneSize() throws {
        let content = KeySelectorGridMetrics.sheetSize(for: .list).width - 36
        let columns = KeySelectorGridMetrics.columns(fitting: content)
        let side = KeySelectorGridMetrics.squareSide(fitting: content, columns: columns)

        XCTAssertEqual(columns, 12)
        XCTAssertGreaterThanOrEqual(side, KeySelectorGridMetrics.minimumSquare)
        XCTAssertLessThanOrEqual(side, KeySelectorGridMetrics.maximumSquare)

        // One row of squares fits the width the sheet gives it, gaps included: the grid is a
        // grid, not a column that scrolls sideways.
        XCTAssertLessThanOrEqual(Double(columns) * side + Double(columns - 1) * KeySelectorGridMetrics.gap, content + Self.slack)

        let measured = measure(try XCTUnwrap(Self.option("Play/Pause")), side: side)
        XCTAssertEqual(measured.square, CGSize(width: side, height: side))
        XCTAssertLessThanOrEqual(
            measured.label.width, side - 2 * Self.inset + 1,
            "the catalogue's longest short spelling does not fit the squares the List sheet draws"
        )
    }

    // MARK: - Measuring the real square

    /// The square at `side`, laid out, and asked what it drew.
    private func measure(_ option: KeySelectorOption, side: Double) -> ChoiceGridSquareMeasurement {
        var measured = ChoiceGridSquareMeasurement(square: .zero, label: .zero)
        let host = NSHostingView(
            rootView: ChoiceGridSquare(
                item: option,
                side: side,
                parameterName: "Key Press",
                isCurrent: false,
                isCursor: false,
                isHovered: false,
                identifier: "keyselector.option.\(option.identifier)",
                action: {},
                onMeasure: { measured = $0 }
            )
            .temperTheme()
        )
        host.frame = NSRect(origin: .zero, size: CGSize(width: side, height: side))

        // A host lays out synchronously, but these values are reported from inside a geometry
        // pass, which is one step behind: lay out, let the run loop deliver that pass, lay out
        // again so a size that changed is reported at its settled value
        // (`ProfileRowLayoutTests` measures the same way).
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        return measured
    }

    /// The offered option whose keycap reads `short`, in the catalogue's text convention.
    private static func option(_ short: String) -> KeySelectorOption? {
        KeySelectorModel(
            editor: .hidUsage(keyboardMax: UInt32.max, consumerMax: UInt32.max),
            usageEncoding: .pagePrefixed,
            modifierDisplay: .text
        ).options.first { $0.short == short }
    }
}
