import XCTest
@testable import Tempered

/// A behaviour parameter's fixed choice: which control it gets, what its options are called,
/// what each one says, and — the part that matters most — what it says when this app does
/// not know the set.
///
/// The Behaviour Picker and the Combos route both edit a binding parameter from the
/// keyboard's own metadata, and since the Key Selector's squares arrived both surfaces ask
/// the same question of the same value (`BehaviourParameterEditor.choice`). These tests are
/// about that value, because everything a person sees on the resulting sheet — a square's
/// word, the line under it, a menu row's label, a screen reader's hint — is computed there
/// rather than in a view.
///
/// Five things are pinned, and the last three are the honesty rules:
///
/// - **The threshold** (`BehaviourChoiceLayout`): a grid only where a menu would be a list
///   nobody reads, and which of ZMK's real behaviours that is.
/// - **The authored notes**, exactly: their set, their labels, and the numbers they attach to.
/// - **The device's names first**: an option the keyboard named is labelled with its own word,
///   and the authored one is only the fallback (`BehaviourAlternativesTests` pins the rule
///   itself; here it is pinned against the real command sets).
/// - **The fallback** for an option set this app cannot know: every option the metadata
///   reported is offered, and none of them is given a meaning that was never said.
/// - **The editor's contract**, unchanged: only an enumeration is a choice at all.
final class BehaviourChoiceTests: XCTestCase {
    // MARK: - Fixtures: the real behaviours, as ZMK reports them

    /// `&bt` as `behavior_bt.c` reports it: **two** alternative sets, with
    /// `dt-bindings/zmk/bt.h`'s numbering — `BT_CLR 0`, `BT_NXT 1`, `BT_PRV 2`, `BT_SEL 3`,
    /// `BT_CLR_ALL 4`, `BT_DISC 5` — and the firmware's own per-value names. One fixture,
    /// shared with `BehaviourAlternativesTests`.
    private static var bluetooth: BehaviourMetadata { BehaviourMetadataFixtures.bluetooth }

    /// `&out`: `OUT_TOG 0`, `OUT_USB 1`, `OUT_BLE 2` — **unnamed**, which is the case this
    /// app's authored labels exist for. Upstream sends `Toggle Outputs` and friends; a
    /// keyboard that sends nothing gets the fallback rather than a blank menu.
    private static let outputs = BehaviourMetadataFixtures.metadata(
        id: 11,
        name: "Output Selection",
        param1: (0...2).map { BehaviourMetadataFixtures.constant($0) }
    )

    /// `&rgb_ug`: the thirteen commands `dt-bindings/zmk/rgb.h` numbers 0…12, which is the
    /// no-argument set `behavior_rgb_underglow.c` reports — also unnamed here.
    private static let underglow = BehaviourMetadataFixtures.metadata(
        id: 12,
        name: "Underglow",
        param1: (0...12).map { BehaviourMetadataFixtures.constant($0) }
    )

    /// One cell of a behaviour, as every alternative describes it — the cell a control is
    /// built from, which is what makes `&bt`'s six commands reachable from one menu.
    private static func choice(
        _ metadata: BehaviourMetadata,
        index: Int = 0,
        matching values: [UInt32] = []
    ) -> BehaviourChoice {
        let parameter = metadata.admittedParameter(cell: index, matching: values)
        return BehaviourParameterEditor(parameter).choice(
            behaviourName: metadata.displayName,
            parameterName: metadata.parameterName(at: index, matching: values)
        )!
    }

    // MARK: - The threshold

    /// A grid of two squares is worse than a menu, and a menu of twelve is worse than a grid:
    /// four is where the two meet, and the number is in one place.
    func testTheThresholdIsFourAndOnlyALongerSetBecomesAGrid() {
        XCTAssertEqual(BehaviourChoiceLayout.gridThreshold, 4)

        XCTAssertEqual(BehaviourChoiceLayout.forOptionCount(0), .menu)
        XCTAssertEqual(BehaviourChoiceLayout.forOptionCount(1), .menu)
        XCTAssertEqual(BehaviourChoiceLayout.forOptionCount(2), .menu, "two squares are worse than a menu")
        XCTAssertEqual(BehaviourChoiceLayout.forOptionCount(4), .menu, "four still reads in a menu")
        XCTAssertEqual(BehaviourChoiceLayout.forOptionCount(5), .grid, "five is where the menu starts being a list")
        XCTAssertEqual(BehaviourChoiceLayout.forOptionCount(12), .grid)
    }

    /// Which of the app's real behaviours get which control — pinned, because a change to the
    /// threshold is a change to every one of these rows.
    ///
    /// The metadata mirrors the firmware's own tables; the names are the devicetree
    /// `display-name`s (`bluetooth.dtsi`, `outputs.dtsi`, `rgb_underglow.dtsi`).
    ///
    /// `&bt` is a **grid** because both of its sets are read: four commands in one and two in
    /// the other is six values, not four. A client that read only the first set drew four and
    /// made two of ZMK's Bluetooth commands unchoosable.
    func testTheRealBehavioursGetTheControlTheirSetDeserves() {
        XCTAssertEqual(Self.choice(Self.bluetooth).layout, .grid, "`&bt` reports six commands across two sets")
        XCTAssertEqual(Self.choice(Self.outputs).layout, .menu, "`&out` reports three")
        XCTAssertEqual(Self.choice(Self.underglow).layout, .grid, "`&rgb_ug` reports thirteen")

        XCTAssertEqual(
            Self.choice(Self.bluetooth).options.map(\.short),
            [
                "Clear Selected Profile", "Next Profile", "Previous Profile",
                "Select Profile", "Clear All Profiles", "Disconnect Profile",
            ],
            "the keyboard's own names, and both alternatives' commands"
        )
        XCTAssertEqual(
            Self.choice(Self.outputs).options.map(\.short),
            ["Toggle", "USB", "BLE"],
            "a keyboard that names nothing gets this app's authored words"
        )
        XCTAssertEqual(Self.choice(Self.underglow).options.count, 13)
    }

    /// The rest of the app's own behaviour table — the Synthetic Temper's, which is this
    /// repository's one statement about what a keyboard reports — is **unchanged**: every
    /// other behaviour describes a range, a layer or a usage, and none of them becomes a
    /// choice.
    ///
    /// That is the "keep the metadata's contract" rule as a test: adding the grid to
    /// enumerations cannot have moved a stepper, a layer menu or the Key Selector. `&bt` is
    /// the one enumeration, and it is one because the firmware sends one — see
    /// `SyntheticDeviceSessionTests` for the wire half of that claim.
    func testOnlyTheTempersBluetoothBecomesAChoice() {
        for behaviour in TemperBehaviour.allCases where behaviour != .bluetooth {
            let editors = behaviour.metadata
                .flatMap { $0.param1 + $0.param2 }
                .map { BehaviourParameterEditor(BehaviourParameter(cell: [$0])) }
            for editor in editors {
                if case .enumeration = editor {
                    XCTFail("\(behaviour.displayName) reports an enumeration; this test's premise is that none does")
                }
                XCTAssertNil(
                    editor.choice(behaviourName: behaviour.displayName, parameterName: "Command"),
                    "\(behaviour.displayName)'s parameter is not a closed set"
                )
            }
        }

        let bluetooth = BehaviourMetadata(.with {
            $0.id = TemperBehaviour.bluetooth.localID
            $0.displayName = TemperBehaviour.bluetooth.displayName
            $0.metadata = TemperBehaviour.bluetooth.metadata
        })
        let choice = BehaviourParameterEditor(bluetooth.admittedParameter(cell: 0, matching: []))
            .choice(behaviourName: bluetooth.displayName, parameterName: "Command")
        XCTAssertEqual(choice?.options.count, 6, "`&bt` reports six commands across its two sets")
    }

    /// Only an enumeration is a choice. A range is a stepper, a layer is the keymap's own list
    /// of names, a usage is the Key Selector's, and a cell that takes nothing has no control —
    /// so `choice(behaviourName:parameterName:)` answers `nil` for all four and the callers
    /// leave those branches exactly as they were.
    func testOnlyAnEnumerationIsAChoice() {
        let described = [
            [BehaviourMetadataFixtures.range(0, 4)],
            [BehaviourMetadataFixtures.layer()],
            [BehaviourMetadataFixtures.usage()],
        ]
        for descriptions in described {
            let parameter = BehaviourMetadataFixtures
                .metadata(name: "Synthetic", param1: descriptions)
                .parameters[0]
            XCTAssertNil(
                BehaviourParameterEditor(parameter).choice(behaviourName: "Synthetic", parameterName: "Value"),
                "a cell of \(descriptions.count) non-constant description is not a closed set"
            )
        }

        // A cell that declares nothing: `BehaviorParameterNil` has no domain, so a trailing
        // one is dropped and the behaviour has no parameter to edit at all.
        XCTAssertTrue(
            BehaviourMetadataFixtures.metadata(name: "Nil", param1: [BehaviourMetadataFixtures.nothing()])
                .parameters.isEmpty
        )
        let none = BehaviourParameter(name: "", domains: [])
        XCTAssertEqual(BehaviourParameterEditor(none), .hidden)
        XCTAssertNil(BehaviourParameterEditor(none).choice(behaviourName: "Synthetic", parameterName: "Value"))
    }

    // MARK: - The authored notes, pinned

    /// The three command sets this app knows, and every number it attaches a meaning to.
    ///
    /// Pinned twice over: the sets' names (what makes a behaviour recognisable) and each
    /// value's label. A note attached to the wrong number is a sentence about a key somebody
    /// does not have, so `BehaviourChoiceNotes`'s doc comment records where each number comes
    /// from and this test records what it says.
    func testTheAuthoredNoteSetIsPinned() {
        XCTAssertEqual(BehaviourChoiceNotes.commandSets.count, 3)

        let expected: [(names: [String], labels: [UInt32: String])] = [
            (["bluetooth", "bt"], [0: "Clear", 1: "Next", 2: "Previous", 3: "Select", 4: "Clear All", 5: "Disconnect"]),
            (["output selection", "outputs", "output"], [0: "Toggle", 1: "USB", 2: "BLE", 3: "None"]),
            (
                ["underglow", "rgb underglow", "rgb_ug"],
                [
                    0: "Toggle", 1: "On", 2: "Off", 3: "Hue +", 4: "Hue −",
                    5: "Sat +", 6: "Sat −", 7: "Bright +", 8: "Bright −",
                    9: "Speed +", 10: "Speed −", 11: "Next FX", 12: "Previous FX",
                ]
            ),
        ]

        for (set, wanted) in zip(BehaviourChoiceNotes.commandSets, expected) {
            XCTAssertEqual(set.behaviours, wanted.names, "the names that identify \(wanted.names[0])")
            XCTAssertFalse(
                set.parameterName?.isEmpty ?? true,
                "each set names its parameter cell: a cell of constants carries no name of its own"
            )
            XCTAssertEqual(
                set.commands.mapValues(\.label), wanted.labels,
                "\(wanted.names[0])'s commands, by the firmware's own numbering"
            )
            for (value, option) in set.commands {
                XCTAssertFalse(option.note.isEmpty, "\(wanted.names[0]) \(value) says nothing")
                XCTAssertEqual(
                    option.note.first, option.note.first?.lowercased().first,
                    "a note is a phrase the detail line continues: \(option.note)"
                )
                XCTAssertFalse(option.note.hasSuffix("."), "a note takes no full stop mid-line: \(option.note)")
                XCTAssertLessThan(option.note.count, 80, "a note longer than the line is a note nobody reads")
                XCTAssertLessThanOrEqual(option.label.count, 12, "a square holds one short word: \(option.label)")
            }
        }
    }

    /// The values that must stay unknown, and the behaviours that must stay un-named — the
    /// refusal, pinned so a later "let's guess for everything" is a failing test.
    func testTheSetsAndValuesThisAppCannotKnowGetNothing() {
        // A behaviour whose options are numbers and nothing else.
        for name in ["Synthetic Widget", "Ext Power", "Soft Off", "Key Press", ""] {
            for value in UInt32(0)...12 {
                XCTAssertNil(
                    BehaviourChoiceNotes.option(behaviour: name, value: value),
                    "\(name.isEmpty ? "(unnamed)" : name) \(value) is not a set this app knows"
                )
            }
        }

        // A known behaviour, at a value its own firmware does not define: `&bt` stops at 5
        // and `&out` at 3, and `&rgb_ug` at 12 in the set it reports.
        XCTAssertNil(BehaviourChoiceNotes.option(behaviour: "Bluetooth", value: 6))
        XCTAssertNil(BehaviourChoiceNotes.option(behaviour: "Output Selection", value: 4))
        XCTAssertNil(BehaviourChoiceNotes.option(behaviour: "Underglow", value: 13))
    }

    /// A device's display name is its own copy, so the match tolerates case and spacing and
    /// nothing else: `Bluetooth`, `bluetooth` and `  BLUETOOTH ` are one behaviour, and
    /// `Blue tooth` is not.
    func testABehaviourIsRecognisedByNameWhateverCaseAndSpacingTheDeviceUses() {
        XCTAssertNotNil(BehaviourChoiceNotes.option(behaviour: "Bluetooth", value: 1))
        XCTAssertNotNil(BehaviourChoiceNotes.option(behaviour: "bluetooth", value: 1))
        XCTAssertNotNil(BehaviourChoiceNotes.option(behaviour: "  BLUETOOTH  ", value: 1))
        XCTAssertEqual(BehaviourChoiceNotes.normalised("Output   Selection"), "output selection")
        XCTAssertNotNil(BehaviourChoiceNotes.option(behaviour: "Output   Selection", value: 0))
        XCTAssertNil(BehaviourChoiceNotes.option(behaviour: "Blue tooth", value: 1))
    }

    // MARK: - What an option says

    /// A known command: its authored name on the square, and the detail line naming the key,
    /// the behaviour and the sentence — the shape the Key Selector's line has.
    func testAKnownCommandIsNamedAndExplained() throws {
        let choice = Self.choice(Self.bluetooth)

        let next = try XCTUnwrap(choice.option(for: 1))
        XCTAssertEqual(next.short, "Next Profile", "the keyboard's own name for the value")
        XCTAssertEqual(next.voiceOverName, "Next Profile, option 1", "the device's value is always announced")
        XCTAssertEqual(
            next.explanation,
            "Next Profile · Bluetooth — switch to the next paired Bluetooth profile",
            "the device's name as the label, this app's sentence as the explanation"
        )
        XCTAssertEqual(
            next.actionHint(parameter: "Command"),
            "Sets Command to Next Profile — switch to the next paired Bluetooth profile"
        )

        let toggle = try XCTUnwrap(Self.choice(Self.outputs).option(for: 0))
        XCTAssertEqual(toggle.explanation, "Toggle · Output Selection — switch the output between Bluetooth and USB")

        XCTAssertEqual(
            choice.restingExplanation(for: 4),
            "Clear All Profiles · Bluetooth — clear the pairing of every Bluetooth profile",
            "at rest the line describes the value the parameter holds"
        )
    }

    // MARK: - The honest fallback

    /// An option set this app has never seen: every option the metadata reported is offered —
    /// the completeness rule, checked against the metadata rather than against the notes —
    /// and not one of them is given a meaning.
    func testAnUnknownSetOffersEveryOptionAndInventsNothing() throws {
        let values: [UInt32] = [3, 11, 20, 21, 40, 41]
        let metadata = BehaviourMetadataFixtures.metadata(
            id: 4095,
            name: "Synthetic Widget",
            param1: values.map { BehaviourMetadataFixtures.constant($0) }
        )
        let choice = Self.choice(metadata)

        // Completeness: the offered values are the metadata's own, in its own order.
        let reported = metadata.parameters[0].admittedDomains.compactMap(\.constantValue)
        XCTAssertEqual(choice.options.map(\.value), reported.sorted(), "every value the device reported")
        XCTAssertEqual(choice.options.count, reported.count, "and nothing else")

        for option in choice.options {
            XCTAssertNil(option.authored, "this app knows nothing about \(option.behaviourName) \(option.value)")
            XCTAssertEqual(option.short, "\(option.value)", "so the square draws the device's number")
            XCTAssertEqual(option.voiceOverName, "Option \(option.value)")
            XCTAssertEqual(
                option.explanation,
                "\(option.value) · Synthetic Widget · the keyboard names this option only by its number",
                "the line says what the device said and stops there"
            )
            XCTAssertEqual(option.actionHint(parameter: "Mode"), "Sets Mode to \(option.value)")
        }

        // The control is the caller's: an unknown set is graded by its length like any other.
        XCTAssertEqual(choice.layout, .grid, "six options is a grid whatever the set is")
    }

    /// A value the parameter holds that its own reported set does not carry: the resting line
    /// says so rather than going blank, which is the one state a `Picker` used to show as
    /// nothing at all.
    func testTheRestingLineSaysWhenTheSetDoesNotCarryTheValue() {
        let choice = Self.choice(Self.bluetooth)
        XCTAssertFalse(choice.options.contains { $0.value == 9 })
        XCTAssertEqual(
            choice.restingExplanation(for: 9),
            "9 · Bluetooth · not one of the options this keyboard reports"
        )
    }

    /// The device's half and this app's half stay apart: a set the app knows adds names, but
    /// the value a square writes is always the device's own — so a pick is the number the
    /// write path would have written from the menu.
    func testEveryOfferedOptionIsAValueTheWritePathAdmits() {
        for metadata in [Self.bluetooth, Self.outputs, Self.underglow] {
            let editor = BehaviourParameterEditor(metadata.admittedParameter(cell: 0, matching: []))
            let choice = editor.choice(behaviourName: metadata.displayName, parameterName: "Command")!
            let menu = editor.options(layerIDs: [], layerNames: [:])

            XCTAssertEqual(
                choice.options.map(\.value), menu.map(\.value),
                "the grid offers exactly the menu's values — one write path, two drawings"
            )
            for option in choice.options {
                XCTAssertEqual(editor.clamped(option.value), option.value, "\(option.value) is written as itself")
            }
        }
    }

    // MARK: - The line under the squares

    /// The other grid answers the shared line's four states the same way, and its sentences
    /// name the command and the behaviour: hover, focus, cursor, and the value it holds.
    func testTheLineResolvesTheSameFourStatesForABehaviourChoice() {
        let choice = Self.choice(Self.underglow)
        let grid = choice.grid(columns: 6)
        let resting = choice.restingExplanation(for: 1)

        XCTAssertEqual(grid.detail(hovered: 0, focused: 1, cursor: 2, resting: resting).state, .hovered)
        XCTAssertEqual(
            grid.detail(hovered: 0, focused: 1, cursor: 2, resting: resting).text,
            "Toggle · Underglow — turn the underglow on or off"
        )
        XCTAssertEqual(grid.detail(hovered: nil, focused: 2, cursor: 3, resting: resting).state, .focused)
        XCTAssertEqual(grid.detail(hovered: nil, focused: nil, cursor: 2, resting: resting).state, .cursor)
        XCTAssertEqual(grid.detail(hovered: nil, focused: nil, cursor: nil, resting: resting).state, .resting)
        XCTAssertEqual(
            grid.detail(hovered: nil, focused: nil, cursor: nil, resting: resting).text,
            "On · Underglow — turn the underglow on"
        )

        for option in choice.options {
            XCTAssertFalse(option.explanation.isEmpty, "\(option.short) has no line")
        }
    }

    // MARK: - The squares

    /// The set as the shared grid draws it: one section, no heading — a parameter's options
    /// are a closed set, not a catalogue with groups — and the grid's rows are the options
    /// chunked at the column count the sheet measured.
    func testTheSetIsOneUnheadedSectionOfSquares() {
        let choice = Self.choice(Self.underglow)
        let grid = choice.grid(columns: 6)

        XCTAssertEqual(grid.sections.count, 1)
        XCTAssertEqual(grid.sections[0].title, "", "no heading: the sheet's header names the behaviour already")
        XCTAssertEqual(grid.sections[0].options.map(\.value), Array(UInt32(0)...12))
        XCTAssertEqual(grid.rows.map(\.count), [6, 6, 1], "thirteen squares at six across is two full rows and one")

        // The shared grid's own arithmetic answers for this set too, which is the point of
        // moving it: ↓ from the first square is the square below it, not the next one.
        XCTAssertEqual(grid.value(moving: .down, from: 0), 6)
        XCTAssertEqual(grid.value(moving: .right, from: 0), 1)
        XCTAssertEqual(grid.value(moving: .down, from: 12), 12, "the ends hold")
    }
}
