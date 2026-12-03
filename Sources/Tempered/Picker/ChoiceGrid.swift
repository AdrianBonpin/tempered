import Foundation

/// One thing a choice grid offers as a square: a value, the word drawn on the square, and
/// the sentence that says what picking it does.
///
/// The two grids in the app are the Key Selector's catalogue and a behaviour parameter's
/// enumeration, and their squares differ in what the words *mean* — a keycap's short
/// spelling (`VOL+`) versus a firmware command's only name (`3`) — not in what a square
/// needs. This protocol is that shared shape, so the drawing, the pointer tracking, the
/// cursor's arithmetic and the detail line exist once and both callers are fed through it.
///
/// Every member is the item's own answer rather than a lookup the view would make: a
/// square must never be labelled by one table and written by another.
protocol ChoiceGridItem: Identifiable, Equatable, Sendable {
    /// The value a pick writes — also the square's identity, so two squares cannot share
    /// one and one square cannot be drawn under a value it does not write.
    var value: UInt32 { get }

    /// What is drawn on the square: the shortest true spelling, one line.
    var short: String { get }

    /// The line under the grid when this square is the one being explained:
    /// `VOL+ · Volume Up · Media`, `Next · Bluetooth — switch to the next paired profile`.
    /// Never empty — the detail line's height and its readability both depend on that.
    var explanation: String { get }

    /// What a screen reader announces for the square. The square's own text is one short
    /// word, so this carries whatever else identifies it.
    var voiceOverName: String { get }

    /// What activating the square does, named for the parameter it writes, so a hint can
    /// say `Writes A to Key Press` rather than the `Writes A` it shortened to.
    func actionHint(parameter: String) -> String
}

extension ChoiceGridItem {
    /// The value is the identity: a square is what it writes.
    var id: UInt32 { value }
}

/// The numbers both choice grids draw with.
///
/// Here rather than in either sheet's metrics because a square is a square: the Key
/// Selector's list and a behaviour's closed set chunk their rows with the same gap, and two
/// copies of it is how a sheet's column arithmetic and its squares come to disagree.
enum ChoiceGridMetrics {
    /// The gap between neighbouring squares, and between rows.
    static let gap: Double = 6

    /// The inset a square's label keeps from the square's own border, on each side. Not zero: a
    /// label that reached the border read as if it were spilling out of the square, which is one
    /// of the things the owner saw on a behaviour's options.
    static let inset: Double = 3
}

/// Which way an arrow key moves the grid's cursor.
///
/// A direction rather than a delta because a grid is not a list: ↓ moves to the square
/// *below* (same column) and holds at the last row, while ←/→ move in reading order and
/// hold at the ends. `ChoiceGrid` is the only place that arithmetic lives, so a sheet's key
/// handler is three lines and a test can drive the movement without a window.
enum ChoiceGridDirection: Sendable, Equatable {
    case up
    case down
    case left
    case right
}

/// One heading of a choice grid, and the options filed under it.
///
/// `title` is empty for a grid that has no headings — a behaviour's parameter is one closed
/// set, not a catalogue — and the view draws no heading line for it.
struct ChoiceGridSection<Item: ChoiceGridItem>: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let options: [Item]

    /// This section's squares, chunked into rows of the grid's column count. Only the
    /// section's last row can be short.
    let rows: [ChoiceGrid<Item>.Row]
}

/// A choice grid as a value: rows of squares under whatever headings the caller has, and
/// the arithmetic that moves the cursor through them.
///
/// Pure data — the same relationship `KeySelectorKeyboardLayout` has to its drawn board. It
/// holds no view state and draws nothing: it is what a test can ask "which square is below
/// this one?" and "which square is the pointer over?" without a window. The view supplies
/// the one number this cannot know (`columns`) and renders what it is given.
///
/// ## Why sections become rows here
///
/// A heading costs a row, so a group's last row can be short: with eight columns, a group of
/// ten squares is one full row and one of two, and the square *below* the second of the two
/// is the next group's second square — not the tenth square of the flattened list. Chunking
/// the options into rows per section is what makes ↓ land where a person sees it land;
/// arithmetic over a flat array would drift by one row per short group, which is how a
/// cursor ends up under a square that is not under it.
struct ChoiceGrid<Item: ChoiceGridItem>: Equatable, Sendable {
    /// One drawn row of squares.
    struct Row: Identifiable, Equatable, Sendable {
        /// The row's place in the whole grid, in reading order — unique across sections,
        /// which is what a `ForEach` needs because two groups' first rows are both row 0
        /// of their own section.
        let id: Int

        /// The squares in this row, left to right. Only the grid's last row and each
        /// section's last row can be short.
        let options: [Item]
    }

    /// How many squares a row holds at the width the caller measured.
    let columns: Int

    /// The headings, in the caller's order. A section's `title` may be empty — a behaviour's
    /// closed set has no heading — and the view then draws no heading line for it.
    let sections: [ChoiceGridSection<Item>]

    init(sections: [ChoiceGridSection<Item>], columns: Int) {
        self.init(
            sections: sections.map { (id: $0.id, title: $0.title, options: $0.options) },
            columns: columns
        )
    }

    init(sections: [(id: String, title: String, options: [Item])], columns: Int) {
        let columns = max(1, columns)
        self.columns = columns
        var chunked: [ChoiceGridSection<Item>] = []
        var nextRow = 0
        for section in sections {
            var rows: [Row] = []
            var start = 0
            while start < section.options.count {
                let end = min(start + columns, section.options.count)
                rows.append(Row(id: nextRow + rows.count, options: Array(section.options[start..<end])))
                start = end
            }
            nextRow += rows.count
            chunked.append(
                ChoiceGridSection(
                    id: section.id,
                    title: section.title,
                    options: section.options,
                    rows: rows
                )
            )
        }
        self.sections = chunked
    }

    /// Every row of every section, in reading order — the list ↓/←/→ walk.
    var rows: [[Item]] { sections.flatMap(\.rows).map(\.options) }

    /// Every square, in reading order. For the Key Selector, equal to the model's matches
    /// for the same search: the grid is the list, arranged.
    var options: [Item] { sections.flatMap(\.options) }

    /// Where the cursor goes from `cursor` — or where the first arrow lands, when nothing
    /// has moved it yet.
    ///
    /// The ends **hold** rather than wrapping, as the list's did: a ↓ at the bottom of the
    /// grid stays put instead of jumping to the top, because a cursor that teleports picks
    /// the wrong key for anyone holding the arrow down. A `nil` cursor lands on the first
    /// square for ↓/→ and the last for ↑/←, so the first arrow key is always a visible
    /// move rather than a no-op.
    func value(moving direction: ChoiceGridDirection, from cursor: UInt32?) -> UInt32? {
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
            // A short row (a section's last, or the grid's) has no square in the cursor's
            // column: the square under that column is the row's last, as it looks.
            let row = rows[target]
            return row[min(position.column, row.count - 1)].value
        }
    }

    /// The square whose value this is, when the grid is drawing it. A search can drop the
    /// square a stale cursor names, and a device can report a value its own option list does
    /// not carry, so every lookup is optional.
    func option(for value: UInt32) -> Item? {
        options.first { $0.value == value }
    }

    /// What the line under the grid says: the pointer first, then keyboard focus, then the
    /// arrow cursor, and when nothing has claimed the line, the caller's resting sentence
    /// (the binding's own explanation). Four states, one height.
    ///
    /// The resolution lives here rather than in each sheet because it is the rule that keeps
    /// the line from ever being blank or from describing a square the grid is not drawing:
    /// a hovered value the search dropped falls through to the next state instead of
    /// emptying the line.
    func detail(
        hovered: UInt32?,
        focused: UInt32?,
        cursor: UInt32?,
        resting: String
    ) -> ChoiceGridDetail {
        if let hovered, let option = option(for: hovered) {
            return ChoiceGridDetail(state: .hovered, text: option.explanation)
        }
        if let focused, let option = option(for: focused) {
            return ChoiceGridDetail(state: .focused, text: option.explanation)
        }
        if let cursor, let option = option(for: cursor) {
            return ChoiceGridDetail(state: .cursor, text: option.explanation)
        }
        return ChoiceGridDetail(state: .resting, text: resting)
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

/// What the line under a choice grid is describing, and the words it draws.
///
/// Four states and one height: the line must never look empty and must never move, or moving
/// the pointer across the squares would make the grid jump under the pointer. A value rather
/// than a view so both grids' sheets are asserted to say the same things without a window.
struct ChoiceGridDetail: Equatable, Sendable {
    /// Which claim the line is making.
    enum State: String, Sendable, CaseIterable {
        /// The square under the pointer — the first thing the line describes.
        case hovered

        /// The square the keyboard's focus is on: Tab through the grid explains what it
        /// lands on, because a cursor nobody can see is not navigation.
        case focused

        /// The square the arrow keys landed on.
        case cursor

        /// Nothing has claimed the line, so it describes the value the parameter holds.
        case resting
    }

    let state: State
    let text: String

    /// The word in the line's left margin — the same four words the Key Selector has drawn
    /// since its squares arrived.
    var label: String {
        switch state {
        case .hovered: "HOVER"
        case .focused: "FOCUS"
        case .cursor: "CURSOR"
        case .resting: "CURRENT"
        }
    }
}
