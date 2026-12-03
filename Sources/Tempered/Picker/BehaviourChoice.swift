import Foundation

/// How a behaviour parameter's closed set is edited: a menu, or a grid of squares.
///
/// ## The threshold, in one place
///
/// A **grid of two squares is worse than a menu**: two buttons floating where one menu
/// sits cost more room than they save, and a menu already shows the current choice in the
/// control. A **menu of twelve is worse than a grid**: it is a list nobody reads, opened to
/// find one of a dozen commands whose names are numbers. Four is where the two meet, so
/// `more than four options` is a grid and `two to four` stays the menu the picker always
/// had.
///
/// The number lives here rather than at the call sites because both surfaces that edit a
/// binding parameter — the Behaviour Picker's parameter area and the Combos route's form —
/// must agree: a set that is a grid in one and a menu in the other is two answers to one
/// question.
///
/// ## Which of the app's real behaviours that is
///
/// Pinned by `BehaviourChoiceTests`, and it is a narrower answer than "every behaviour with
/// a fixed set":
///
/// | Behaviour | The device reports | Control |
/// | --- | --- | --- |
/// | `&bt` | **two sets**: four commands, then two commands + a profile index (six values in all) | **grid** |
/// | `&out` | four commands | menu |
/// | `&rgb_ug` | thirteen commands | **grid** |
/// | every behaviour of the Temper's own table | ranges, layers and usages only | unchanged |
///
/// `&bt` is a grid because the *alternatives are read together*: a command cell that lists
/// four values in one set and two in another offers six, and six is past the threshold. A
/// keyboard that reports six Bluetooth commands gets a grid, because the rule is the count
/// and not the behaviour: this type knows no behaviour by name.
///
/// The two alternatives also mean the grid **cannot** be the whole editor for `&bt`: picking
/// Select Profile reveals the profile cell, whose value is not a command at all
/// (`BehaviourDraft.visibleParameters`).
enum BehaviourChoiceLayout: Equatable, Sendable {
    /// A `Picker` menu, the control these parameters had before the grid existed.
    case menu

    /// The shared choice grid (`ChoiceGridView`), the same squares the Key Selector draws.
    case grid

    /// More options than this is a grid; a menu holds up to and including it.
    static let gridThreshold = 4

    /// Which control a set of `optionCount` options gets.
    static func forOptionCount(_ optionCount: Int) -> BehaviourChoiceLayout {
        optionCount > gridThreshold ? .grid : .menu
    }
}

/// One option of a behaviour parameter's closed set, as a square or a menu row draws it.
///
/// The device's half and this app's half are kept apart on purpose:
///
/// - `deviceName` is what the keyboard called the option — the `display_name` the firmware
///   puts on a `constant` description ("Next Profile", "Toggle Outputs"). It is preferred as
///   the **label** wherever a value is named, because a name the device sent beats one this
///   app made up; and the value it writes is always announced, so a screen-reader user always
///   has the number too.
/// - `authored` is what `BehaviourChoiceNotes` knows about that value, and `nil` for a set
///   this app cannot know. It supplies the word when the device named nothing, and the
///   explanation always.
///
/// When both are `nil` — an unnamed value of an unknown set — the square draws the number,
/// the detail line says the behaviour it belongs to and **nothing about what it does**, and
/// that refusal is the point: a guessed sentence here is the same class of lie as a hex
/// keycap. When the device *did* name it, the line says the device's name rather than
/// claiming the keyboard was silent.
struct BehaviourChoiceOption: ChoiceGridItem {
    /// The value a pick writes.
    let value: UInt32

    /// The keyboard's own name for the option, or `nil` when it sent none.
    let deviceName: String?

    /// The behaviour whose parameter this is, as the device named it: the detail line names
    /// it, because "Next" says nothing about *what* is next.
    let behaviourName: String

    /// What this app knows about the value, when it knows the set.
    let authored: BehaviourChoiceNotes.Option?

    /// What the square draws, and what a menu row says: **the device's name** where it sent
    /// one, then the authored command name, and the number only when neither exists.
    var short: String { deviceName ?? authored?.label ?? "\(value)" }

    /// The authored sentence, when there is one.
    var note: String? { authored?.note }

    /// The line under the grid when this square is the one being explained.
    ///
    /// - **A known command**: `Clear Selected Profile · Bluetooth — clear the pairing of the
    ///   active Bluetooth profile`.
    /// - **A value the device never named, of a set this app cannot explain**: `3 · Bluetooth ·
    ///   the keyboard names this option only by its number`. The line names what the device
    ///   said and stops there: it does not guess, and it does not look empty. This sentence is
    ///   said **only when the name really is empty** — a device that named its commands must
    ///   never be reported as having sent numbers.
    /// - **A value the device named but this app cannot explain**: the device's own name, and
    ///   the refusal to invent a meaning beside it.
    var explanation: String {
        let identity = "\(short) · \(behaviourName)"
        if let note { return "\(identity) — \(note)" }
        if deviceName == nil {
            return "\(identity) · the keyboard names this option only by its number"
        }
        return "\(identity) · the keyboard names this option and says nothing about what it does"
    }

    /// What VoiceOver announces: the device's own word for the option and the value it writes,
    /// so the square's label is never a word the device did not say.
    var voiceOverName: String {
        deviceName == nil && authored == nil
            ? "Option \(value)"
            : "\(short), option \(value)"
    }

    /// What activating the square does, named for the parameter it writes: `Sets Command to
    /// Next Profile — switch to the next paired Bluetooth profile`.
    func actionHint(parameter: String) -> String {
        guard let note else { return "Sets \(parameter) to \(short)" }
        return "Sets \(parameter) to \(short) — \(note)"
    }
}

/// A behaviour parameter's closed set, as one choice grid: what the set is, how it should be
/// edited, and the line each of its options gets.
///
/// A value rather than a view, so the two things that matter can be tested without a window:
/// which options are offered (all of them, whatever the metadata said — completeness is
/// checked against the metadata, never against this app's notes), and what each option says.
struct BehaviourChoice: Equatable, Sendable {
    /// The behaviour's display name, as the device reported it.
    let behaviourName: String

    /// The parameter's name, as the keyboard reported it (`Command`, `Output`), already
    /// resolved by the caller's `Value 2` fallback.
    let parameterName: String

    /// Every option the device reported, in the metadata's order (its values, sorted).
    let options: [BehaviourChoiceOption]

    /// Which control the set gets. A property rather than a caller's decision, so both
    /// surfaces ask the same question of the same value.
    var layout: BehaviourChoiceLayout { .forOptionCount(options.count) }

    /// The option the parameter holds, when the device offers it.
    func option(for value: UInt32) -> BehaviourChoiceOption? {
        options.first { $0.value == value }
    }

    /// What the line under the grid reads when nothing is hovered, focused or cursored: the
    /// current option's own explanation, or — for a value this set does not carry — a
    /// sentence saying so, because the line must never be blank and its height must never
    /// move.
    func restingExplanation(for value: UInt32) -> String {
        option(for: value)?.explanation
            ?? "\(value) · \(behaviourName) · not one of the options this keyboard reports"
    }

    /// The set as the shared grid draws it: one section, no heading — a parameter's options
    /// are a closed set, not a catalogue with groups.
    func grid(columns: Int) -> ChoiceGrid<BehaviourChoiceOption> {
        ChoiceGrid(
            sections: [(id: "options", title: "", options: options)],
            columns: columns
        )
    }
}

extension BehaviourParameterEditor {
    /// The closed set this parameter offers, or `nil` for an editor a grid has no business
    /// with: a range is a stepper, a layer is a list of names the keymap reported, a HID
    /// usage is the Key Selector's job, and a hidden cell has nothing to edit.
    ///
    /// This is the **only** place an enumeration becomes a choice grid, so the two surfaces
    /// that render one cannot diverge, and neither can offer a value the write path would
    /// refuse: the options are the metadata's own, unchanged — the union of every alternative
    /// set's account of this cell, so a value that belongs to the other alternative is still
    /// reachable here.
    func choice(behaviourName: String, parameterName: String) -> BehaviourChoice? {
        guard case let .enumeration(options) = self else { return nil }
        return BehaviourChoice(
            behaviourName: behaviourName,
            parameterName: parameterName,
            options: options.map { option in
                BehaviourChoiceOption(
                    value: option.value,
                    deviceName: option.deviceName,
                    behaviourName: behaviourName,
                    authored: BehaviourChoiceNotes.option(
                        behaviour: behaviourName,
                        value: option.value
                    )
                )
            }
        )
    }
}

/// The behaviour-choice sheet's one set of numbers: how wide a square is, how many fit, and
/// how big the sheet is.
///
/// Written as data so a test can hold the sheet to its promises without a window, and changed once
/// when the owner looked at it: six commands were drawn as **one stretched row of six cramped
/// tiles** whose labels were shrunk to about eight points and hugged the border, with a band of
/// empty panel under them. What the numbers say now:
///
/// - a square is a square, at least `minimumSquare` across, and its label may wrap to **two
///   lines** (`ChoiceGridSquare.labelLines`) so a command name is set as words rather than
///   squeezed until it fits one line;
/// - the column count is **balanced** against the set rather than "as many as fit"
///   (`columns(fitting:optionCount:)`): six commands are three columns of two rows, not one row
///   of six, and thirteen are five, five and three — the last row is never a widow;
/// - the sheet's height follows the rows it draws, so the band under the grid is gone.
enum BehaviourChoiceGridMetrics {
    /// The smallest and largest square, in points. A word like `Disconnect` needs about 60 points
    /// of text at the caption size, which the 92-point minimum leaves room for inside the square's
    /// three-point inset without shrinking; the maximum stops a set of six from growing tiles into
    /// walls — the grid is then centred in the sheet's width instead.
    static let minimumSquare: Double = 92
    static let maximumSquare: Double = 150

    /// The smallest screen the app supports, and the margin a sheet leaves on it, so the
    /// picker never opens bigger than the display it is drawn on.
    static let smallestScreen = CGSize(width: 1280, height: 800)
    static let screenMargin: Double = 60

    /// The sheet's width: six 96-point squares across, which is the row width a command name
    /// needs (`Previous FX`, `Disconnect`) and still a picker rather than a window. The grid is
    /// centred inside it, so a set that balances into fewer columns keeps air on both sides rather
    /// than a hole on one.
    static let width: Double = 640

    /// The sheet's shortest and tallest height. The height is the chrome plus the grid's rows
    /// between these two bounds, so a two-row set and a three-row set get the sheets they need —
    /// and the tallest still fits the smallest supported screen with room for the menu bar and the
    /// dock, which a test holds it to.
    static let minimumHeight: Double = 260
    static let maximumHeight: Double = 520

    /// Everything in the sheet that is not the grid: its 18-point padding twice, the four
    /// 10-point gaps between the five stacked pieces, and the header, rule, detail line and
    /// footer themselves. Measured once, so a change to the sheet's chrome shows up as a
    /// mismatched grid rather than as a sheet that clips its last row — the layout test
    /// compares this against the height the grid is actually given.
    static let chromeHeight: Double = 120

    /// The sheet's size for a set of `optionCount` options: the width above, and the height its
    /// balanced rows need — two rows for `&bt`'s six commands, three for `&rgb_ug`'s thirteen.
    static func sheetSize(forOptionCount optionCount: Int) -> CGSize {
        let content = width - 36
        let columns = columns(fitting: content, optionCount: optionCount)
        let side = squareSide(fitting: content, columns: columns)
        let rows = rowCount(forOptionCount: optionCount, columns: columns)
        let grid = Double(rows) * side + Double(max(0, rows - 1)) * ChoiceGridMetrics.gap
        let height = min(maximumHeight, max(minimumHeight, (chromeHeight + grid).rounded(.up)))
        return CGSize(width: width, height: height)
    }

    /// How many rows a set of `optionCount` options draws at `columns`.
    static func rowCount(forOptionCount optionCount: Int, columns: Int) -> Int {
        max(1, Int((Double(max(optionCount, 0)) / Double(max(1, columns))).rounded(.up)))
    }

    /// How many squares fit across `width` at the smallest square — the ceiling the balanced count
    /// is worked under, so a square never drops below `minimumSquare`.
    static func fittingColumns(fitting width: Double) -> Int {
        guard width > 0, width.isFinite else { return 1 }
        let gap = ChoiceGridMetrics.gap
        let atSmallest = Int((width + gap) / (minimumSquare + gap))
        let atLargest = Int(((width + gap) / (maximumSquare + gap)).rounded(.up))
        return max(1, max(atSmallest, atLargest))
    }

    /// How many columns a set of `optionCount` options is drawn in, at a content width of `width`.
    ///
    /// The rule, in the owner's words: *a balanced grid rather than one stretched row*. Only a
    /// column count that draws **at least two rows** is considered (one row of six is the shape
    /// the owner saw), and of those the closest to a square grid wins — `columns / rows` nearest
    /// 1, preferring more columns on a tie.
    ///
    /// A set that divides evenly is taken first, because a full rectangle beats an almost-full
    /// one: ten commands are five by two, not four, four and a row of two. Only when no divisor
    /// draws two rows — thirteen is prime — is a partial last row allowed, and then it must not be
    /// a **widow** (fewer than half the columns), which is why thirteen is five, five and three
    /// rather than four, four, four and one.
    ///
    /// A set that qualifies for none of that — four options at a narrow width — falls back to the
    /// widest row that fits, which is what the grid drew before this rule and is never wrong, only
    /// less even.
    static func columns(fitting width: Double, optionCount count: Int) -> Int {
        let fitting = fittingColumns(fitting: width)
        let wanted = min(max(count, 1), fitting)
        guard wanted > 2 else { return wanted }

        func shape(_ columns: Int) -> Double {
            abs(log(Double(columns) / Double(rowCount(forOptionCount: count, columns: columns))))
        }

        func best(_ candidates: (Int) -> Bool) -> Int? {
            var winner: (columns: Int, shape: Double)?
            for columns in stride(from: wanted, through: 2, by: -1) where candidates(columns) {
                let measured = shape(columns)
                guard let current = winner else {
                    winner = (columns, measured)
                    continue
                }
                if measured < current.shape - 0.0001 {
                    winner = (columns, measured)
                }
            }
            return winner?.columns
        }

        func drawsTwoRows(_ columns: Int) -> Bool {
            rowCount(forOptionCount: count, columns: columns) >= 2
        }

        // A full rectangle: the set divides evenly into at least two rows.
        if let even = best({ drawsTwoRows($0) && count % $0 == 0 }) {
            return even
        }
        // Otherwise a partial last row, as long as it is not a widow.
        if let ragged = best({ columns in
            guard drawsTwoRows(columns) else { return false }
            let rows = rowCount(forOptionCount: count, columns: columns)
            let lastRow = count - (rows - 1) * columns
            return Double(lastRow) * 2 >= Double(columns)
        }) {
            return ragged
        }
        return wanted
    }

    /// One square's side at `width` with `columns` of them across: what is left after the gaps,
    /// shared evenly, and never wider than `maximumSquare` — a set that balances into few columns
    /// gets air around its grid rather than tiles grown into walls.
    static func squareSide(fitting width: Double, columns: Int) -> Double {
        let columns = max(1, columns)
        let shared = max(0, (width - ChoiceGridMetrics.gap * Double(columns - 1)) / Double(columns))
        return min(shared, maximumSquare)
    }
}
