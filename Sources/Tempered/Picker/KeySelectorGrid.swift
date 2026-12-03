import Foundation

/// Which way an arrow key moves the Key Selector's cursor over the grid of squares.
///
/// A direction rather than a delta because the grid is not a list: ↓ moves to the square
/// *below* (same column) and holds at the last row, while ←/→ move in reading order and
/// hold at the ends. `KeySelectorGrid` is the only place that arithmetic lives, so the
/// sheet's key handler is three lines and a test can drive the movement without a window.
enum KeySelectorGridDirection: Sendable, Equatable {
    case up
    case down
    case left
    case right
}

/// The Key Selector's **List** view laid out as a grid of keycap squares: the catalogue's
/// headings, each with its rows of squares, and the arithmetic that moves the cursor
/// through them.
///
/// Pure data — the same relationship `KeySelectorKeyboardLayout` has to its drawn board.
/// It holds no view state and draws nothing: it is what a test can ask "which square is
/// below this one?" and "how many squares fit this width?" without a window, which is the
/// only way the cursor's movement can be pinned. The view supplies the one number this
/// cannot know (`columns`, from the sheet's width) and renders what it is given.
///
/// ## Why sections become rows here
///
/// The model's `sections` are the catalogue's groups with their matching options, and the
/// sheet draws each group under its own heading. A heading costs a row, so a group's last
/// row can be short: with eight columns, a group of ten squares is one full row and one of
/// two, and the square *below* the second of the two is the next group's second square —
/// not the tenth square of the flattened list. Chunking the options into rows per section
/// is what makes ↓ land where a person sees it land; arithmetic over a flat array would
/// drift by one row per short group, which is how a cursor ends up under a square that is
/// not under it.
struct KeySelectorGrid: Equatable, Sendable {
    /// One drawn row of squares.
    struct Row: Identifiable, Equatable, Sendable {
        /// The row's place in the whole grid, in reading order — unique across sections,
        /// which is what a `ForEach` needs because two groups' first rows are both row 0
        /// of their own section.
        let id: Int

        /// The squares in this row, left to right. Only the grid's last row and each
        /// group's last row can be short.
        let options: [KeySelectorOption]
    }

    /// One heading, and the rows filed under it.
    struct Section: Identifiable, Equatable, Sendable {
        let group: KeycodeCatalogue.Group
        let rows: [Row]

        var id: String { group.rawValue }
        var title: String { group.title }

        /// Every square under this heading, in reading order.
        var options: [KeySelectorOption] { rows.flatMap(\.options) }
    }

    /// How many squares a row holds at the width the sheet currently is
    /// (`KeySelectorGridMetrics.columns(fitting:)`).
    let columns: Int

    /// The headings, in the catalogue's order, with no empty one — exactly the model's
    /// `sections`, chunked.
    let sections: [Section]

    init(sections: [KeySelectorSection], columns: Int) {
        let columns = max(1, columns)
        var nextRow = 0
        self.columns = columns
        self.sections = sections.map { section in
            var rows: [Row] = []
            var start = section.options.startIndex
            while start < section.options.endIndex {
                let end = min(start + columns, section.options.endIndex)
                rows.append(Row(id: nextRow, options: Array(section.options[start..<end])))
                nextRow += 1
                start = end
            }
            return Section(group: section.group, rows: rows)
        }
    }

    /// Every row of every section, in reading order — the list ↓/←/→ walk.
    var rows: [[KeySelectorOption]] { sections.flatMap { $0.rows.map(\.options) } }

    /// Every square, in reading order. Equal to `KeySelectorModel.matches` for the same
    /// search: the grid is the list, arranged.
    var options: [KeySelectorOption] { sections.flatMap(\.options) }

    /// Where the cursor goes from `cursor` — or where the first arrow lands, when nothing
    /// has moved it yet.
    ///
    /// The ends **hold** rather than wrapping, as the list's did: a ↓ at the bottom of the
    /// grid stays put instead of jumping to the top, because a cursor that teleports picks
    /// the wrong key for anyone holding the arrow down. A `nil` cursor lands on the first
    /// square for ↓/→ and the last for ↑/←, so the first arrow key is always a visible
    /// move rather than a no-op.
    func value(moving direction: KeySelectorGridDirection, from cursor: UInt32?) -> UInt32? {
        let rows = self.rows
        guard let first = rows.first?.first else { return nil }
        guard let cursor, let position = position(of: cursor) else {
            switch direction {
            case .up, .left: return rows.last?.last?.value
            case .down, .right: return first.value
            }
        }

        switch direction {
        case .left, .right:
            // Reading order, which crosses a heading the way reading does.
            let ordered = rows.flatMap { $0 }
            guard let index = ordered.firstIndex(where: { $0.value == position.value }) else {
                return position.value
            }
            let next = index + (direction == .right ? 1 : -1)
            // The ends hold rather than wrap.
            guard ordered.indices.contains(next) else { return position.value }
            return ordered[next].value
        case .up, .down:
            let target = position.row + (direction == .down ? 1 : -1)
            guard rows.indices.contains(target) else { return position.value }
            // A short row (a group's last, or the grid's) has no square in the cursor's
            // column: the square under that column is the row's last, as it looks.
            let row = rows[target]
            return row[min(position.column, row.count - 1)].value
        }
    }

    /// Where one square is, as a row and a column in the whole grid.
    private func position(of value: UInt32) -> (row: Int, column: Int, value: UInt32)? {
        for (rowIndex, row) in rows.enumerated() {
            if let column = row.firstIndex(where: { $0.value == value }) {
                return (rowIndex, column, value)
            }
        }
        return nil
    }
}

/// The grid's one set of numbers: how wide a square is, how many fit the sheet, and how
/// big the sheet itself is per view mode.
///
/// Written as data so a test can hold the sheet to its promises without a window: the
/// squares stay inside a key's size range at the sheet's width, and both modes fit the
/// smallest screen the app supports (1280 × 800), with room for the menu bar, the dock and
/// the window's own chrome.
enum KeySelectorGridMetrics {
    /// The gap between neighbouring squares, and between rows.
    static let gap: Double = 6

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
    /// - **Keyboard** is 900 × 520. The drawn board is a fixed 651 × 210 (its unit is 24
    ///   points, `KeySelectorKeyboardView`), so a 660-point sheet left a third of itself
    ///   empty under the board. 900 keeps it a picker rather than a popover, and the board
    ///   is centred in the width it draws in, so the slack is air rather than a hole on one
    ///   side.
    ///
    /// Both fit the smallest supported screen with room for the menu bar and the dock
    /// (`smallestScreen`, `screenMargin`), which a test holds them to.
    static func sheetSize(for mode: KeySelectorViewMode) -> CGSize {
        switch mode {
        case .list: CGSize(width: 820, height: 620)
        case .keyboard: CGSize(width: 900, height: 520)
        }
    }

    /// How many squares fit across `width`: as many as fit at the smallest square, and
    /// never so few that a square grows past the largest.
    static func columns(fitting width: Double) -> Int {
        guard width > 0, width.isFinite else { return 1 }
        let atSmallest = Int((width + gap) / (minimumSquare + gap))
        let atLargest = Int(((width + gap) / (maximumSquare + gap)).rounded(.up))
        return max(1, max(atSmallest, atLargest))
    }

    /// One square's side at `width` with `columns` of them across: what is left after the
    /// gaps, shared evenly. It is the same number SwiftUI's flexible columns compute, which
    /// is what lets the label be measured at exactly the width it is drawn at.
    static func squareSide(fitting width: Double, columns: Int) -> Double {
        let columns = max(1, columns)
        return max(0, (width - gap * Double(columns - 1)) / Double(columns))
    }
}
