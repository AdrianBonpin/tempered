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
/// | `&bt` | four commands (ZMK's first metadata set) | menu |
/// | `&out` | three commands | menu |
/// | `&rgb_ug` | thirteen commands | **grid** |
/// | every behaviour of the Temper's own table | ranges, layers and usages only | unchanged |
///
/// A keyboard that reports six Bluetooth commands gets a grid, because the rule is the
/// count and not the behaviour: this type knows no behaviour by name.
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
/// - `deviceLabel` is what the keyboard called the option — in practice the **number** it is,
///   because the pinned proto carries no per-value name. It is always announced, so a
///   screen-reader user always has the value a pick writes, even where this app knows a
///   better word for it.
/// - `authored` is what `BehaviourChoiceNotes` knows about that value, and `nil` for a set
///   this app cannot know. When it is `nil` the square draws the number, the detail line
///   says the behaviour it belongs to and **nothing about what it does**, and that refusal
///   is the point: a guessed sentence here is the same class of lie as a hex keycap.
struct BehaviourChoiceOption: ChoiceGridItem {
    /// The value a pick writes.
    let value: UInt32

    /// The device's own word for the option. Its `constant`'s number, unless the metadata
    /// ever grows names.
    let deviceLabel: String

    /// The behaviour whose parameter this is, as the device named it: the detail line names
    /// it, because "Next" says nothing about *what* is next.
    let behaviourName: String

    /// What this app knows about the value, when it knows the set.
    let authored: BehaviourChoiceNotes.Option?

    /// What the square draws, and what a menu row says: the authored command name where
    /// there is one, and the device's number where there is not.
    var short: String { authored?.label ?? deviceLabel }

    /// The authored sentence, when there is one.
    var note: String? { authored?.note }

    /// The line under the grid when this square is the one being explained.
    ///
    /// - **A known command**: `Next · Bluetooth — switch to the next paired Bluetooth profile`.
    /// - **An unknown value of an unknown set**: `3 · Bluetooth · the keyboard names this
    ///   option only by its number`. The line names what the device said and stops there: it
    ///   does not guess, and it does not look empty.
    /// - **An option the device named but this app cannot explain** (a proto with names, or a
    ///   behaviour this app has not met): the device's own name, and the same refusal.
    var explanation: String {
        let identity = "\(short) · \(behaviourName)"
        if let note { return "\(identity) — \(note)" }
        if short == "\(value)" {
            return "\(identity) · the keyboard names this option only by its number"
        }
        return "\(identity) · the keyboard names this option and says nothing about what it does"
    }

    /// What VoiceOver announces: the device's value always, and the authored name beside it
    /// where there is one, so the square's label is never a word the device did not say.
    var voiceOverName: String {
        authored == nil ? "Option \(deviceLabel)" : "\(short), option \(deviceLabel)"
    }

    /// What activating the square does, named for the parameter it writes: `Sets Command to
    /// Next — switch to the next paired Bluetooth profile`.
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

    /// The parameter's name, as the device reported it (`Command`, `Output`). Empty names
    /// are the caller's business: the picker already falls back to `Value 2`.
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
    /// refuse: the options are the metadata's own, unchanged.
    func choice(behaviourName: String, parameterName: String) -> BehaviourChoice? {
        guard case let .enumeration(options) = self else { return nil }
        return BehaviourChoice(
            behaviourName: behaviourName,
            parameterName: parameterName,
            options: options.map { option in
                BehaviourChoiceOption(
                    value: option.value,
                    deviceLabel: option.label,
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
/// Written as data so a test can hold the sheet to its promises without a window. The squares
/// are wider than a keycap's minimum because they hold **words** (`Previous`, `Bright +`)
/// rather than two or three letters, and the sheet is narrower than the Key Selector's
/// because a closed set is a dozen items rather than a catalogue of three hundred.
enum BehaviourChoiceGridMetrics {
    /// The gap between neighbouring squares, and between rows — `ChoiceGridView`'s own.
    static let gap: Double = 6

    /// The smallest and largest square, in points. A word like `Disconnect` needs about 60
    /// points of text at the caption size, which the 92-point minimum leaves room for inside
    /// the square's three-point inset without shrinking; past 120 the squares are a wall.
    static let minimumSquare: Double = 92
    static let maximumSquare: Double = 120

    /// The smallest screen the app supports, and the margin a sheet leaves on it, so the
    /// picker never opens bigger than the display it is drawn on.
    static let smallestScreen = CGSize(width: 1280, height: 800)
    static let screenMargin: Double = 60

    /// The sheet's width: six 96-point squares across, which is the row width a command name
    /// needs (`Previous FX`, `Disconnect`) and still a picker rather than a window.
    static let width: Double = 640

    /// The sheet's shortest and tallest height. A short set — `&bt`'s six commands — is one
    /// row of squares and a lot of sheet, so the sheet is sized to what it draws rather than
    /// being one fixed box: the height is the chrome plus the grid's rows, between these two
    /// bounds. The tallest is three rows (`&rgb_ug`'s thirteen commands) and still fits the
    /// smallest supported screen with room for the menu bar and the dock, which a test holds
    /// it to.
    static let minimumHeight: Double = 260
    static let maximumHeight: Double = 520

    /// Everything in the sheet that is not the grid: its 18-point padding twice, the four
    /// 10-point gaps between the five stacked pieces, and the header, rule, detail line and
    /// footer themselves. Measured once, so a change to the sheet's chrome shows up as a
    /// mismatched grid rather than as a sheet that clips its last row — the layout test
    /// compares this against the height the grid is actually given.
    static let chromeHeight: Double = 120

    /// The sheet's size for a set of `optionCount` options: the width above, and the height
    /// its rows need — one row for `&bt`'s six commands, three for `&rgb_ug`'s thirteen.
    static func sheetSize(forOptionCount optionCount: Int) -> CGSize {
        let content = width - 36
        let columns = columns(fitting: content)
        let side = squareSide(fitting: content, columns: columns)
        let rows = max(1, Int((Double(optionCount) / Double(columns)).rounded(.up)))
        let grid = Double(rows) * side + Double(max(0, rows - 1)) * gap
        let height = min(maximumHeight, max(minimumHeight, (chromeHeight + grid).rounded(.up)))
        return CGSize(width: width, height: height)
    }

    /// How many squares fit across `width`: as many as fit at the smallest square, and never
    /// so few that a square grows past the largest — the same rule as
    /// `KeySelectorGridMetrics.columns(fitting:)`, with the wider square.
    static func columns(fitting width: Double) -> Int {
        guard width > 0, width.isFinite else { return 1 }
        let atSmallest = Int((width + gap) / (minimumSquare + gap))
        let atLargest = Int(((width + gap) / (maximumSquare + gap)).rounded(.up))
        return max(1, max(atSmallest, atLargest))
    }

    /// One square's side at `width` with `columns` of them across: what is left after the
    /// gaps, shared evenly — the number SwiftUI's flexible columns compute.
    static func squareSide(fitting width: Double, columns: Int) -> Double {
        let columns = max(1, columns)
        return max(0, (width - gap * Double(columns - 1)) / Double(columns))
    }
}
