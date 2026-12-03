import Foundation

/// The Key Selector's **List** view laid out as a grid of keycap squares: the catalogue's
/// headings, each with its rows of squares, and the arithmetic that moves the cursor
/// through them.
///
/// The grid itself is `ChoiceGrid` — the same arrangement, squares, cursor arithmetic and
/// detail-line resolution a behaviour parameter's enumeration uses, because a keycap and a
/// firmware command are the same *square* whatever their words mean. What is left here is
/// the one thing the shared grid cannot know: which catalogue **group** each row belongs to,
/// so a test can say "these are the Letters" and the view can print the heading the
/// catalogue gives it. The Key Selector's behaviour is unchanged by that move, and its tests
/// (`KeySelectorGridTests`, `KeySelectorGridLayoutTests`) hold it to the same rows, the same
/// cursor and the same square sizes it had before.
struct KeySelectorGrid: Equatable, Sendable {
    /// One heading, and the rows filed under it.
    struct Section: Identifiable, Equatable, Sendable {
        let group: KeycodeCatalogue.Group
        let rows: [ChoiceGrid<KeySelectorOption>.Row]

        var id: String { group.rawValue }
        var title: String { group.title }

        /// Every square under this heading, in reading order.
        var options: [KeySelectorOption] { rows.flatMap(\.options) }
    }

    /// The arrangement the shared grid draws.
    let content: ChoiceGrid<KeySelectorOption>

    /// The catalogue group each section came from, in the same order as `content.sections`.
    private let groups: [KeycodeCatalogue.Group]

    init(sections: [KeySelectorSection], columns: Int) {
        content = ChoiceGrid(
            sections: sections.map { choice in
                (id: choice.id, title: choice.title, options: choice.options)
            },
            columns: columns
        )
        groups = sections.map(\.group)
    }

    /// How many squares a row holds at the width the sheet currently is
    /// (`KeySelectorGridMetrics.columns(fitting:)`).
    var columns: Int { content.columns }

    /// The headings, in the catalogue's order, with no empty one — exactly the model's
    /// `sections`, chunked.
    var sections: [Section] {
        zip(groups, content.sections).map { group, section in
            Section(group: group, rows: section.rows)
        }
    }

    /// Every row of every section, in reading order — the list ↓/←/→ walk.
    var rows: [[KeySelectorOption]] { content.rows }

    /// Every square, in reading order. Equal to `KeySelectorModel.matches` for the same
    /// search: the grid is the list, arranged.
    var options: [KeySelectorOption] { content.options }

    /// Where the cursor goes from `cursor` — or where the first arrow lands, when nothing
    /// has moved it yet. `ChoiceGrid`'s arithmetic, which is the same for both grids.
    func value(moving direction: ChoiceGridDirection, from cursor: UInt32?) -> UInt32? {
        content.value(moving: direction, from: cursor)
    }

    /// What the line under the grid says: the pointer, then focus, then the cursor, then the
    /// binding's resting explanation.
    func detail(
        hovered: UInt32?,
        focused: UInt32?,
        cursor: UInt32?,
        resting: String
    ) -> ChoiceGridDetail {
        content.detail(hovered: hovered, focused: focused, cursor: cursor, resting: resting)
    }
}

/// The Key Selector's arrow directions are the shared grid's: the sheet imports one name,
/// and a test that drives `KeySelectorGrid.value(moving:from:)` never has to know the key
/// selector is not the only grid in the app.
typealias KeySelectorGridDirection = ChoiceGridDirection

/// The grid's one set of numbers: how wide a square is, how many fit the sheet, and how
/// big the sheet itself is per view mode.
///
/// Written as data so a test can hold the sheet to its promises without a window: the
/// squares stay inside a key's size range at the sheet's width, and both modes fit the
/// smallest screen the app supports (1280 × 800), with room for the menu bar, the dock and
/// the window's own chrome.
enum KeySelectorGridMetrics {
    /// The smallest and largest square, in points. A square is a keycap: too small and its
    /// short spelling is unreadable, too large and the grid is a wall of one word per row.
    static let minimumSquare: Double = 56
    static let maximumSquare: Double = 72

    /// The smallest screen the app supports, and the margin a sheet leaves on it, so a
    /// picker never opens taller or wider than the display it is drawn on.
    static let smallestScreen = CGSize(width: 1280, height: 800)
    static let screenMargin: Double = 60

    /// The sheet's size, per view mode: a picker rather than a popover, sized to what the
    /// mode actually draws.
    ///
    /// - **List** is 820 × 620, which is twelve squares of about 60 points across and six
    ///   rows in view: a group like Letters or the keypad reads at a glance instead of being
    ///   scrolled through.
    /// - **Keyboard** is `keyboardSheetSize`: a picker's width, and exactly the height the board
    ///   needs at that width. The board is drawn at whatever scale fills the room it is given
    ///   (`KeySelectorKeyboardMetrics`), so the sheet follows the drawing instead of a fixed box —
    ///   a fixed 900 × 520 sheet left a third of itself empty under a 648-point board, which is the
    ///   owner's note.
    ///
    /// Both fit the smallest supported screen with room for the menu bar and the dock
    /// (`smallestScreen`, `screenMargin`), which a test holds them to.
    static func sheetSize(for mode: KeySelectorViewMode) -> CGSize {
        switch mode {
        case .list: CGSize(width: 820, height: 620)
        case .keyboard: keyboardSheetSize
        }
    }

    /// The Keyboard mode's width: a picker that still fits inside the app's own window, because a
    /// sheet wider than its window overhangs it. The board is scaled to fill the content width this
    /// leaves (the width less the sheet's 18-point padding twice).
    static let keyboardWidth: Double = 1000

    /// Everything in the Keyboard sheet that is not the board or its note: the sheet's 18-point
    /// padding twice, the four 10-point gaps between its five stacked pieces, the header row, the
    /// search field, the hairline and the footer line. Measured once, so a change to the sheet's
    /// chrome shows up as a mismatched board rather than as a sheet that clips its last key — a
    /// test compares this against the board's own size. Being a couple of points short would only
    /// make the board a hair smaller than it could be (it fits the room it is given, never more).
    static let keyboardChromeHeight: Double = 134

    /// The Keyboard sheet: the width above, and the height its board — plus the note under it — 
    /// actually needs at that width.
    static var keyboardSheetSize: CGSize {
        let content = keyboardWidth - 36
        let scale = KeySelectorKeyboardMetrics.scale(
            fitting: CGSize(width: content, height: .infinity)
        )
        let board = KeySelectorKeyboardMetrics.size(atScale: scale)
        let height = keyboardChromeHeight + board.height + KeySelectorKeyboardMetrics.noteBand
        return CGSize(width: keyboardWidth, height: height.rounded(.up))
    }

    /// How many squares fit across `width`: as many as fit at the smallest square, and
    /// never so few that a square grows past the largest.
    static func columns(fitting width: Double) -> Int {
        guard width > 0, width.isFinite else { return 1 }
        let gap = ChoiceGridMetrics.gap
        let atSmallest = Int((width + gap) / (minimumSquare + gap))
        let atLargest = Int(((width + gap) / (maximumSquare + gap)).rounded(.up))
        return max(1, max(atSmallest, atLargest))
    }

    /// One square's side at `width` with `columns` of them across: what is left after the
    /// gaps, shared evenly. It is the same number SwiftUI's flexible columns compute, which
    /// is what lets the label be measured at exactly the width it is drawn at.
    static func squareSide(fitting width: Double, columns: Int) -> Double {
        let columns = max(1, columns)
        return max(0, (width - ChoiceGridMetrics.gap * Double(columns - 1)) / Double(columns))
    }
}
