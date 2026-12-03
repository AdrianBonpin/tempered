import AppKit
import SwiftUI
import XCTest
@testable import Tempered

/// The line under a choice grid: the four states it can be in, which one wins, and the fact
/// that it is one fixed height whatever it is saying.
///
/// The line is the grids' primary affordance — the reason the squares are worth more than a
/// list or a menu — so it is also the thing most easily broken by a well-meaning change:
///
/// - **Nothing may make it blank.** A hovered value the search dropped, or a value the
///   parameter holds that its own set does not carry, falls through to a sentence rather
///   than to an empty line.
/// - **Nothing may make it taller.** It sits between the grid and the footer, so a second
///   line would push the footer out of the sheet and make the grid jump under the pointer.
///
/// The resolution is `ChoiceGrid.detail(...)`'s — one rule for both grids — and the drawing
/// is `ChoiceGridDetailLine`'s. Both are pinned here, the second by hosting the view and
/// measuring it, because "this text wrapped" is a fact about a laid-out view.
@MainActor
final class ChoiceGridDetailTests: XCTestCase {
    private static let everything = BehaviourParameterEditor.hidUsage(
        keyboardMax: UInt32.max,
        consumerMax: UInt32.max
    )

    private static var keycodeGrid: KeySelectorGrid {
        let model = KeySelectorModel(
            editor: everything,
            usageEncoding: .pagePrefixed,
            modifierDisplay: .text
        )
        return KeySelectorGrid(sections: model.sections, columns: 12)
    }

    // MARK: - The four states

    /// The precedence, stated as four assertions: the pointer first, then keyboard focus,
    /// then the arrow cursor, and the value the parameter holds when nothing has claimed the
    /// line. The label moves with the state (`HOVER`, `FOCUS`, `CURSOR`, `CURRENT`) so a
    /// person can tell *why* the line is describing a square.
    func testTheLineDescribesHoverThenFocusThenCursorThenTheCurrentValue() {
        // `0x70004` is `A` and `0x700E3` is `LGUI`: two rows the grid really draws.
        let grid = Self.keycodeGrid
        let resting = "LGUI · Left GUI · Modifiers"

        let hovered = grid.detail(hovered: 0x70004, focused: 0x700E3, cursor: 0x700E3, resting: resting)
        XCTAssertEqual(hovered.state, .hovered)
        XCTAssertEqual(hovered.label, "HOVER")
        XCTAssertEqual(hovered.text, "A · Letters")

        let focused = grid.detail(hovered: nil, focused: 0x700E3, cursor: 0x70004, resting: resting)
        XCTAssertEqual(focused.state, .focused)
        XCTAssertEqual(focused.label, "FOCUS")
        XCTAssertEqual(focused.text, "LGUI · Left GUI · Modifiers")

        let cursor = grid.detail(hovered: nil, focused: nil, cursor: 0x70004, resting: resting)
        XCTAssertEqual(cursor.state, .cursor)
        XCTAssertEqual(cursor.label, "CURSOR")
        XCTAssertEqual(cursor.text, "A · Letters")

        let atRest = grid.detail(hovered: nil, focused: nil, cursor: nil, resting: resting)
        XCTAssertEqual(atRest.state, .resting)
        XCTAssertEqual(atRest.label, "CURRENT")
        XCTAssertEqual(atRest.text, resting)
    }

    /// A stale hover — a square a search has just dropped — falls through to the next state
    /// rather than emptying the line, which is the bug the old list avoided by recomputing
    /// and the grid must keep avoiding.
    func testAStaleHoverFallsThroughInsteadOfEmptyingTheLine() {
        var model = KeySelectorModel(
            editor: Self.everything,
            usageEncoding: .pagePrefixed,
            modifierDisplay: .text
        )
        model.setQuery("cmd")
        let filtered = KeySelectorGrid(sections: model.sections, columns: 12)

        // `0x70004` (`A`) was hovered before the search; the search kept only the GUI keys.
        XCTAssertNil(filtered.content.option(for: 0x70004))
        let detail = filtered.detail(
            hovered: 0x70004,
            focused: nil,
            cursor: nil,
            resting: "⌘ · Modifiers"
        )
        XCTAssertEqual(detail.state, .resting, "a dropped square cannot claim the line")
        XCTAssertEqual(detail.text, "⌘ · Modifiers")

    }

    /// Every state's text is non-empty for every option the grid offers: a square that
    /// explained itself with nothing would leave the line looking broken.
    func testNoOptionExplainsItselfWithNothing() {
        for option in Self.keycodeGrid.options {
            XCTAssertFalse(option.explanation.isEmpty, "\(option.short) has no line")
            XCTAssertEqual(
                Self.keycodeGrid.detail(hovered: option.value, focused: nil, cursor: nil, resting: "").state,
                .hovered
            )
        }
    }

    // MARK: - One height

    /// The drawn line is the same height in all four states, and a long sentence does not
    /// make it taller: it truncates instead. Measured through a real host, because the
    /// defect this prevents — a `lineLimit` quietly lost — is invisible in a value.
    func testTheDrawnLineIsOneFixedHeightWhateverItSays() {
        let lines = [
            ChoiceGridDetail(state: .hovered, text: "VOL+ · Volume Up · Media"),
            ChoiceGridDetail(state: .focused, text: "A · Letters"),
            ChoiceGridDetail(
                state: .cursor,
                text: "KPSPC · Keypad Space · Keypad — the space bar on the numeric keypad"
            ),
            ChoiceGridDetail(state: .resting, text: "⌘ · Modifiers"),
            ChoiceGridDetail(
                state: .hovered,
                text: String(repeating: "a long sentence that must truncate rather than wrap ", count: 12)
            ),
        ]

        let heights = lines.map { height(of: $0) }
        for (index, height) in heights.enumerated() {
            XCTAssertEqual(
                height, 16, accuracy: 0.5,
                "line \(index) drew \(height) points tall instead of the line's fixed 16"
            )
        }
        XCTAssertEqual(Set(heights.map { Int($0.rounded()) }), [16], "every state is the same height")
    }

    /// The line at `detail`, laid out in a host at the Key Selector's width, and how tall it
    /// came out.
    private func height(of detail: ChoiceGridDetail) -> Double {
        let host = NSHostingView(
            rootView: ChoiceGridDetailLine(detail: detail, identifier: "test.detail")
                .temperTheme()
                .frame(width: 784)
        )
        host.frame = NSRect(x: 0, y: 0, width: 784, height: 40)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        return Double(host.fittingSize.height)
    }
}
