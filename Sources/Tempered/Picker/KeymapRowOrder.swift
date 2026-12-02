import Foundation

/// The order a quick-assign walks the keys in: left to right, row by row, read
/// out of the Physical Layout's own geometry.
///
/// ## Why index order is not the answer
///
/// The Temper's devicetree happens to declare its keys in row order, so
/// `position + 1` would look right on this one keyboard — and would be wrong the
/// moment a layout declares its matrix in a different order, which is exactly
/// what `matrix_transform` exists to allow. So the order is computed from what
/// the layout declares, and the test asserts the *derived* sequence rather than
/// trusting the index.
///
/// ## The rule, and why it is not simply "sort by y"
///
/// Sorting keys by their vertical centre does not work on this layout, and not by
/// a small margin: each row is *staggered*, so row 1's outermost keys sit 1.06
/// key units low and row 2's innermost keys sit 1.00 unit low — the two rows
/// overlap in y. `&kp Q` (y 0.50–1.56) is at the same height as `&mt RSHFT J`
/// (y 1.50–2.56). No threshold on y separates them; only x does.
///
/// What the layout does declare is a **column lattice**: the ten main columns
/// stand at identical x in every row, because the stagger is applied per column.
/// So:
///
/// 1. A **column** is the keys whose declared left edge is the same. (Exact
///    equality on the wire's centi-units, which is how the firmware writes it: a
///    column shares its x value, not a rounded one. The thumb fan is deliberately
///    offset from the main lattice, so its keys are in columns of their own —
///    which is right, because they are in a different row.)
/// 2. A key's **row** is its rank down its column: the topmost key in a column is
///    row 0, the next row 1, and so on. This is what survives the stagger — the
///    keys of one row are never in the same column as each other.
/// 3. Keys in a column of their own — nothing above or below them — cannot be
///    ranked, so they form the **last row** (in x order). On the Temper that is
///    its six-key thumb row, which is what makes the walk continue from key 29 to
///    key 30 rather than jumping back to a thumb key early.
/// 4. Rows are then ordered by rank, and keys within a row by x.
///
/// Degenerate cases degrade rather than misfire: a one-row layout is a single row
/// of everything in x order; a layout with no keys is no order at all, and
/// `position(after:)` answers `nil`, which the editor reads as "stop".
///
/// ## Where the walk stops
///
/// After the last key in row order the walk **stops**: `position(after:)` returns
/// `nil`, and the editor clears the selection rather than wrapping to the first
/// key. Wrapping would silently move the user's attention from the end of the
/// keyboard back to its start in the middle of a remapping pass; stopping leaves
/// the keyboard untouched and the picker closed, which is an honest end.
struct KeymapRowOrder: Equatable, Sendable {
    /// One entry per row, each the key positions in that row, left to right.
    let rows: [[Int]]

    /// No keys: no rows, and no next key.
    static let empty = KeymapRowOrder(rows: [])

    init(rows: [[Int]]) {
        self.rows = rows
    }

    /// Reads the order out of the layout's geometry.
    init(_ geometry: KeymapGeometry) {
        let keycaps = geometry.keycaps
        guard !keycaps.isEmpty else {
            self.init(rows: [])
            return
        }

        // 1. Columns: keys sharing a declared left edge. Sorted by x first, so a
        // column's first member is its leftmost.
        let byX = keycaps.sorted { lhs, rhs in
            (lhs.rect.minX, lhs.rect.minY) < (rhs.rect.minX, rhs.rect.minY)
        }
        var columns: [[KeycapGeometry]] = []
        for keycap in byX {
            if let last = columns.last, last.first?.rect.minX == keycap.rect.minX {
                columns[columns.count - 1].append(keycap)
            } else {
                columns.append([keycap])
            }
        }

        // 2. Ranks: a key's position down its column, for the columns that stack.
        var rowsByRank: [Int: [Int]] = [:]
        var stackedRowCount = 0
        var loose: [KeycapGeometry] = []
        for column in columns {
            guard column.count > 1 else {
                loose.append(contentsOf: column)
                continue
            }
            let stacked = column.sorted { lhs, rhs in
                (lhs.rect.midY, lhs.rect.midX) < (rhs.rect.midY, rhs.rect.midX)
            }
            stackedRowCount = max(stackedRowCount, stacked.count)
            for (rank, keycap) in stacked.enumerated() {
                rowsByRank[rank, default: []].append(keycap.position)
            }
        }

        // 3. Keys with no column of their own follow the stacked rows.
        if !loose.isEmpty {
            let rank = stackedRowCount == 0 ? 0 : stackedRowCount
            rowsByRank[rank, default: []].append(contentsOf: loose.map(\.position))
        }

        // 4. Rows by rank; keys within a row by x, which is the walking order.
        let xs = Dictionary(uniqueKeysWithValues: keycaps.map { ($0.position, $0.rect.minX) })
        self.init(rows: rowsByRank
            .sorted { $0.key < $1.key }
            .map { _, positions in
                positions.sorted { (xs[$0] ?? 0, $0) < (xs[$1] ?? 0, $1) }
            })
    }

    /// Every key position, in walking order.
    var positions: [Int] {
        rows.flatMap { $0 }
    }

    /// The key after `position` in row order, or `nil` at the end.
    func position(after position: Int) -> Int? {
        let order = positions
        guard let index = order.firstIndex(of: position), order.indices.contains(index + 1) else {
            return nil
        }
        return order[index + 1]
    }

    /// The key before `position` in row order, or `nil` at the start.
    ///
    /// The walk's other direction, and the same rule: read off the derived order so
    /// a canvas that walks backwards (VoiceOver's "Previous key" action) agrees with
    /// quick-assign walking forwards, rather than stepping through the layout's
    /// declaration order.
    func position(before position: Int) -> Int? {
        let order = positions
        guard let index = order.firstIndex(of: position), index > 0 else { return nil }
        return order[index - 1]
    }

    /// Which row a key is in, for the picker's own copy ("row 3 of 4").
    func row(containing position: Int) -> Int? {
        rows.firstIndex { $0.contains(position) }
    }
}
