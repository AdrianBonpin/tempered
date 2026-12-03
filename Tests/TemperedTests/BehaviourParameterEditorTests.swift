import XCTest
@testable import Tempered

/// The Behaviour Picker's parameter editors: every shape the behaviour metadata
/// can express becomes a control, and **nothing** is keyed on a behaviour's id,
/// name or family.
///
/// The proof is a behaviour that exists only in these fixtures — a settled
/// integer and a three-way choice, on a behaviour no code in this app has heard
/// of. If a hard-coded editor had survived anywhere in the derivation, that
/// behaviour would render nothing; instead it renders its own bounds and its own
/// options, which is what the last test asserts.
final class BehaviourParameterEditorTests: XCTestCase {
    private let layerIDs: [UInt32] = [0, 1, 2, 3, 4, 5, 6]
    private let layerNames: [UInt32: String] = [
        0: "KEY", 1: "CTL", 2: "NAV", 3: "NUM", 4: "FUN", 5: "FPS", 6: "FRG",
    ]

    // MARK: - Every shape the protocol can express

    func testABoundedIntegerBecomesARangeEditorWithItsOwnBounds() {
        let parameter = BehaviourMetadataFixtures.metadata(
            name: "Bluetooth",
            param1: [BehaviourMetadataFixtures.range(0, 4, name: "Command")]
        ).parameters[0]

        XCTAssertEqual(BehaviourParameterEditor(parameter), .range(minimum: 0, maximum: 4))
    }

    func testAFixedSetOfValuesBecomesAnEnumeration() {
        let parameter = BehaviourMetadataFixtures.metadata(
            name: "Synthetic Choice",
            param1: [
                BehaviourMetadataFixtures.constant(2),
                BehaviourMetadataFixtures.constant(1),
                BehaviourMetadataFixtures.constant(4),
            ]
        ).parameters[0]

        XCTAssertEqual(
            BehaviourParameterEditor(parameter),
            .enumeration(options: [
                BehaviourParameterOption(value: 1, label: "1"),
                BehaviourParameterOption(value: 2, label: "2"),
                BehaviourParameterOption(value: 4, label: "4"),
            ]),
            "a cell of constants is a closed set, ordered by value"
        )
    }

    /// The device's own name for a fixed value is what the option is labelled with — the
    /// number is only the fallback for a keyboard that named nothing. Both are kept, because
    /// "the keyboard names this option only by its number" must be said only when it is true.
    func testAFixedSetsValuesAreLabelledWithTheDevicesOwnNames() {
        let parameter = BehaviourMetadataFixtures.metadata(
            name: "Bluetooth",
            param1: [
                BehaviourMetadataFixtures.constant(1, name: "Next Profile"),
                BehaviourMetadataFixtures.constant(3, name: "Select Profile"),
                BehaviourMetadataFixtures.constant(5),
            ]
        ).parameters[0]

        XCTAssertEqual(
            BehaviourParameterEditor(parameter),
            .enumeration(options: [
                BehaviourParameterOption(value: 1, label: "Next Profile", deviceName: "Next Profile"),
                BehaviourParameterOption(value: 3, label: "Select Profile", deviceName: "Select Profile"),
                BehaviourParameterOption(value: 5, label: "5"),
            ])
        )
    }

    func testALayerParameterIsOfferedByTheLayersDisplayName() {
        let parameter = BehaviourMetadataFixtures.metadata(
            name: "Momentary Layer",
            param1: [BehaviourMetadataFixtures.layer()]
        ).parameters[0]

        let editor = BehaviourParameterEditor(parameter)
        XCTAssertEqual(editor, .layer)
        XCTAssertEqual(
            editor.options(layerIDs: layerIDs, layerNames: layerNames).map(\.label),
            ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"],
            "layers are offered by the display name the keyboard reported"
        )
    }

    func testAUsageParameterIsOfferedByNameAndBoundedByTheDevice() {
        let parameter = BehaviourMetadataFixtures.metadata(
            name: "Key Press",
            param1: [BehaviourMetadataFixtures.usage()]
        ).parameters[0]

        let editor = BehaviourParameterEditor(parameter)
        XCTAssertEqual(editor, .hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C))

        let options = editor.options(layerIDs: layerIDs, layerNames: layerNames)
        XCTAssertTrue(options.contains(BehaviourParameterOption(value: 0x04, label: "A")))
        XCTAssertTrue(
            options.contains(BehaviourParameterOption(value: 0xE9, label: "VOL+")),
            "the consumer page is inside this domain, so media keys are offered"
        )
        XCTAssertEqual(options.map(\.value), options.map(\.value).sorted(), "offered in usage order")
    }

    func testAModifiersOnlyDomainExcludesTheConsumerPage() {
        // `&mt`'s first parameter: keyboard usages to 0xE7, and no consumer page.
        let parameter = BehaviourMetadataFixtures.metadata(
            name: "Mod Tap",
            param1: [BehaviourMetadataFixtures.modifiers()],
            param2: [BehaviourMetadataFixtures.usage()]
        ).parameters[0]

        let options = BehaviourParameterEditor(parameter)
            .options(layerIDs: layerIDs, layerNames: layerNames, modifierDisplay: .text)

        XCTAssertTrue(options.contains(BehaviourParameterOption(value: 0xE3, label: "LGUI")))
        XCTAssertFalse(
            options.contains { $0.value == 0xE9 },
            "a modifiers-only parameter must not offer volume up"
        )
    }

    func testACellThatTakesNothingHasNoEditor() {
        // A behaviour that declares no cells at all: no parameters, so nothing on
        // screen. (`&none`, `&trans`, `&studio_unlock`.)
        let none = BehaviourMetadataFixtures.metadata(name: "None", param1: [], param2: [])
        XCTAssertTrue(none.parameters.isEmpty)
        XCTAssertEqual(BehaviourParameterEditor(BehaviourParameter(name: "", domains: [])), .hidden)

        // `BehaviorParameterNil` is a cell the keyboard declared and gave no domain
        // to: the behaviour takes no such parameter, so it is not a control.
        let declaredButNil = BehaviourMetadataFixtures.metadata(
            name: "Nil Cell",
            param1: [BehaviourMetadataFixtures.nothing()],
            param2: [BehaviourMetadataFixtures.usage()]
        )
        XCTAssertEqual(
            declaredButNil.parameters.count, 2,
            "a nil cell before a real one keeps its position: dropping it would shift param2 into param1"
        )
        XCTAssertEqual(BehaviourParameterEditor(declaredButNil.parameters[0]), .hidden)
        XCTAssertEqual(
            BehaviourParameterEditor(declaredButNil.parameters[1]),
            .hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C)
        )
    }

    func testAMixedCellTakesTheBroadestDomainItAdmits() {
        // A cell that admits one constant *and* any usage must not be reduced to a
        // one-option list: that would refuse usage writes the keyboard accepts.
        let parameter = BehaviourMetadataFixtures.metadata(
            name: "Mixed",
            param1: [BehaviourMetadataFixtures.constant(1), BehaviourMetadataFixtures.usage()]
        ).parameters[0]

        XCTAssertEqual(
            BehaviourParameterEditor(parameter),
            .hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C)
        )
    }

    // MARK: - Defaults come from the metadata

    func testDefaultsAreTheMetadatasOwnFloors() {
        XCTAssertEqual(BehaviourParameterEditor.range(minimum: 3, maximum: 17).defaultParameter(layerIDs: layerIDs), 3)
        XCTAssertEqual(
            BehaviourParameterEditor.hidden.defaultParameter(layerIDs: layerIDs),
            0
        )
        XCTAssertEqual(
            BehaviourParameterEditor
                .enumeration(options: [
                    BehaviourParameterOption(value: 2, label: "2"),
                    BehaviourParameterOption(value: 4, label: "4"),
                ])
                .defaultParameter(layerIDs: layerIDs),
            2,
            "an enumeration starts at its lowest value, not its first-declared one"
        )
        XCTAssertEqual(
            BehaviourParameterEditor.layer.defaultParameter(layerIDs: [4, 0, 1]),
            4,
            "a layer parameter starts at the first layer the keyboard listed"
        )
        XCTAssertEqual(
            BehaviourParameterEditor.hidUsage(keyboardMax: 0xE7, consumerMax: 0)
                .defaultParameter(layerIDs: layerIDs),
            0x04,
            "a usage starts at the keyboard page's first bindable usage (A)"
        )
        XCTAssertEqual(
            BehaviourParameterEditor.range(minimum: -5, maximum: 9)
                .defaultParameter(layerIDs: layerIDs),
            0,
            "a binding cell is unsigned, so a negative floor becomes zero"
        )
    }

    // MARK: - Nothing invalid reaches the wire

    func testValuesAreClampedIntoTheMetadatasBounds() {
        XCTAssertEqual(BehaviourParameterEditor.range(minimum: 3, maximum: 17).clamped(99), 17)
        XCTAssertEqual(BehaviourParameterEditor.range(minimum: 3, maximum: 17).clamped(0), 3)
        XCTAssertEqual(
            BehaviourParameterEditor
                .enumeration(options: [BehaviourParameterOption(value: 2, label: "2")])
                .clamped(7),
            2,
            "a value outside a closed set falls back to the set's first option"
        )
        XCTAssertEqual(
            BehaviourParameterEditor.hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C).clamped(0xFFF),
            0x29C
        )
        XCTAssertEqual(
            BehaviourParameterEditor.hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C).clamped(0xE9),
            0xE9,
            "a consumer usage inside the consumer bound is kept, not clamped to the keyboard page"
        )
    }

    // MARK: - Usages as real firmware spells them (`page << 16 | id`)

    /// The metadata's bounds are ids **inside a page**, so a page-prefixed value
    /// is clamped within its own page and never against another page's maximum.
    /// `min(0x70014, 0x29C)` = `0x29C` was the whole of the spurious-refusal bug:
    /// a number that is not a usage on any page, written back to a keyboard that
    /// refuses page 0.
    ///
    /// The keyboard page is **not** bounded by `keyboard_max`: that number is the key
    /// report's range, and the firmware's own binding validation
    /// (`validate_hid_usage` in ZMK's `app/src/behavior.c`, which the Temper's pin at
    /// `danielsvane/zmk@504adc5` runs) accepts a keyboard usage by page and id and
    /// refuses only id 0. Clamping to it turned a pick of `K_PP` into Right GUI and
    /// stripped the wrapping off `&kp EXCL` (0x0207001E → `&kp NUMBER_1`). The
    /// consumer page keeps its bound, because there the number *is* the firmware's:
    /// a consumer id above the report's range is refused.
    func testAPagePrefixedUsageIsClampedInsideItsOwnPage() {
        let keyboard = BehaviourParameterEditor.hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C)

        XCTAssertEqual(keyboard.clamped(0x70014), 0x70014, "Q on the keyboard page, kept as sent")
        XCTAssertEqual(
            keyboard.clamped(0x700E7),
            0x700E7,
            "the keyboard page's own maximum is kept"
        )
        XCTAssertEqual(
            keyboard.clamped(0x700F0),
            0x700F0,
            "ZMK's keyboard-page extensions sit above the report range and are writable: `K_WWW` is not Right GUI"
        )
        XCTAssertEqual(
            keyboard.clamped(0x700E8),
            0x700E8,
            "`K_PP` is a keycode the device accepts, so a pick of it is written as Play/Pause"
        )
        XCTAssertEqual(
            keyboard.clamped(0x0207001E),
            0x0207001E,
            "a modifier-wrapped keycode keeps its wrapping — `&kp EXCL` is not `&kp NUMBER_1`"
        )
        XCTAssertEqual(
            keyboard.clamped(0x0C00E9),
            0x0C00E9,
            "a consumer usage is bounded by consumerMax, not by keyboardMax"
        )
        XCTAssertEqual(
            keyboard.clamped(0x0C0FFF),
            0x0C029C,
            "and clamped against the consumer page's own maximum, which the firmware does enforce"
        )
        XCTAssertEqual(
            keyboard.clamped(0x010009),
            0x010009,
            "a page this client has no bounds for is left exactly as the device sent it"
        )
    }

    /// The pre-fill and the offered options are in the **device's** spelling: a
    /// keyboard that reports `0x70014` for `&kp Q` must be asked for `0x70004`,
    /// because its own validation refuses a bare id as an unsupported page.
    func testAPagePrefixedDomainIsPreFilledAndOfferedInTheDevicesSpelling() {
        let editor = BehaviourParameterEditor.hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C)

        XCTAssertEqual(editor.defaultParameter(layerIDs: layerIDs), 0x04, "the bare device gets a bare id")
        XCTAssertEqual(
            editor.defaultParameter(layerIDs: layerIDs, usageEncoding: .pagePrefixed),
            0x70004,
            "the page-prefixed device gets the same usage, spelled the way it spells it"
        )

        let paged = editor.options(layerIDs: layerIDs, layerNames: layerNames, usageEncoding: .pagePrefixed)
        XCTAssertTrue(paged.contains(BehaviourParameterOption(value: 0x70004, label: "A")))
        XCTAssertTrue(
            paged.contains(BehaviourParameterOption(value: 0x0C00E9, label: "VOL+")),
            "the consumer page is spelled with page 0x0C"
        )
        XCTAssertEqual(paged.map(\.value), paged.map(\.value).sorted(), "offered in usage order")

        let bare = editor.options(layerIDs: layerIDs, layerNames: layerNames)
        XCTAssertTrue(bare.contains(BehaviourParameterOption(value: 0x04, label: "A")))
        XCTAssertFalse(
            bare.contains { $0.value == 0x70004 },
            "the bare spelling is what the Synthetic Temper and the demo fixtures use"
        )
    }

    // MARK: - Pre-fill

    func testDraftingTheKeysOwnBehaviourKeepsItsParameters() {
        let modTap = BehaviourMetadataFixtures.metadata(
            id: 7,
            name: "Mod Tap",
            param1: [BehaviourMetadataFixtures.modifiers()],
            param2: [BehaviourMetadataFixtures.usage()]
        )
        let existing = BindingValue(behaviorID: 7, param1: 0xE3, param2: 0x04)

        let draft = BehaviourDraft(metadata: modTap, layerIDs: layerIDs, prefill: existing)
        XCTAssertEqual(draft.parameters, [0xE3, 0x04], "the key's own parameters are what the editors show")
        XCTAssertEqual(draft.binding, existing)
    }

    /// The same, for the spelling real firmware uses: a draft of the key's own
    /// behaviour must be the binding it started from, or the picker writes a
    /// parameter nobody chose.
    func testDraftingTheKeysOwnPagePrefixedBehaviourKeepsItExactly() {
        let keyPress = BehaviourMetadataFixtures.metadata(
            id: 4,
            name: "Key Press",
            param1: [BehaviourMetadataFixtures.usage()]
        )
        let existing = BindingValue(behaviorID: 4, param1: 0x70014, param2: 0)

        let draft = BehaviourDraft(
            metadata: keyPress,
            layerIDs: layerIDs,
            prefill: existing,
            usageEncoding: .pagePrefixed
        )
        XCTAssertEqual(
            draft.parameters, [0x70014, 0],
            "one cell the behaviour takes and the second cell a binding always carries, untouched"
        )
        XCTAssertEqual(draft.visibleParameters.count, 1, "only the cell the behaviour takes has a control")
        XCTAssertEqual(draft.binding, existing, "no write is needed, because nothing changed")
        XCTAssertEqual(draft.usageEncoding, .pagePrefixed)
    }

    /// A key that carries no usage of its own is pre-filled in the device's
    /// spelling, so the one-click write is one the keyboard accepts.
    func testDraftingANewBehaviourOnAPagePrefixedDeviceUsesItsSpelling() {
        let layerTap = BehaviourMetadataFixtures.metadata(
            id: 6,
            name: "Layer Tap",
            param1: [BehaviourMetadataFixtures.layer()],
            param2: [BehaviourMetadataFixtures.usage()]
        )
        let existing = BindingValue(behaviorID: 4, param1: 0x70014, param2: 0)

        let draft = BehaviourDraft(
            metadata: layerTap,
            layerIDs: layerIDs,
            prefill: existing,
            usageEncoding: .pagePrefixed
        )
        XCTAssertEqual(draft.binding, BindingValue(behaviorID: 6, param1: 0, param2: 0x70004))
    }

    func testDraftingADifferentBehaviourPrefillsFromTheMetadata() {
        let layerTap = BehaviourMetadataFixtures.metadata(
            id: 6,
            name: "Layer Tap",
            param1: [BehaviourMetadataFixtures.layer()],
            param2: [BehaviourMetadataFixtures.usage()]
        )
        // The key currently carries `&kp Q`; that must not leak into `&lt`'s cells.
        let keyPress = BindingValue(behaviorID: 0, param1: 0x14, param2: 0)

        let draft = BehaviourDraft(metadata: layerTap, layerIDs: layerIDs, prefill: keyPress)
        XCTAssertEqual(draft.parameters, [0, 0x04], "layer 0 and usage A, both from the metadata")
        XCTAssertEqual(draft.binding, BindingValue(behaviorID: 6, param1: 0, param2: 0x04))
    }

    func testABehaviourWithNoParametersWritesZeroes() {
        let none = BehaviourMetadataFixtures.metadata(id: 1, name: "None")
        let draft = BehaviourDraft(metadata: none, layerIDs: layerIDs)
        XCTAssertTrue(draft.editors.isEmpty)
        XCTAssertEqual(draft.binding, BindingValue(behaviorID: 1, param1: 0, param2: 0))
    }

    func testSettingAParameterClampsIt() {
        let bluetooth = BehaviourMetadataFixtures.metadata(
            id: 10,
            name: "Bluetooth",
            param1: [BehaviourMetadataFixtures.range(0, 4, name: "Command")],
            param2: [BehaviourMetadataFixtures.range(0, 4, name: "Profile")]
        )
        var draft = BehaviourDraft(metadata: bluetooth, layerIDs: layerIDs)
        draft.setParameter(at: 1, to: 99)

        XCTAssertEqual(draft.parameters, [0, 4], "a profile above the keyboard's bound is clamped before it is written")
    }

    // MARK: - Genericity

    /// The test the ticket asks for: a behaviour **no code in this app knows
    /// about**, with a parameter shape drawn from the metadata alone, renders —
    /// and renders its own name, bounds, options and defaults.
    ///
    /// If any layer of the picker had hard-coded a behaviour (by id, by display
    /// name, by family) this behaviour would render an empty editor, appear in no
    /// group, or fail to draft a binding. It does none of those.
    func testAnUnseenBehaviourRendersWithoutACodeChange() {
        let settled = BehaviourMetadataFixtures.range(40, 160, name: "Settle")
        let speed = [
            BehaviourMetadataFixtures.constant(1, name: "Slow"),
            BehaviourMetadataFixtures.constant(2, name: "Medium"),
            BehaviourMetadataFixtures.constant(4, name: "Fast"),
        ]
        let widget = BehaviourMetadataFixtures.metadata(
            id: 4095,
            name: "Synthetic Widget",
            param1: [settled],
            param2: speed
        )

        // Editors, from the metadata.
        XCTAssertEqual(widget.parameterKinds, [.number, .number])
        XCTAssertEqual(
            widget.parameters.map(BehaviourParameterEditor.init),
            [
                .range(minimum: 40, maximum: 160),
                .enumeration(options: [
                    BehaviourParameterOption(value: 1, label: "Slow", deviceName: "Slow"),
                    BehaviourParameterOption(value: 2, label: "Medium", deviceName: "Medium"),
                    BehaviourParameterOption(value: 4, label: "Fast", deviceName: "Fast"),
                ]),
            ]
        )

        // Listed, grouped and searchable, with no table to add it to.
        let catalog = BehaviourCatalog(metadata: [4095: widget])
        XCTAssertEqual(catalog.groups.map(\.title), ["Settle"], "the group is the device's name for its first parameter")
        XCTAssertEqual(catalog.groups(matching: "widget").flatMap(\.entries).map(\.id), [4095])

        // Drafted and written, pre-filled from the metadata's own floor.
        var draft = BehaviourDraft(metadata: widget, layerIDs: layerIDs)
        XCTAssertEqual(draft.binding, BindingValue(behaviorID: 4095, param1: 40, param2: 1))
        draft.setParameter(at: 1, to: 4)
        XCTAssertEqual(draft.binding, BindingValue(behaviorID: 4095, param1: 40, param2: 4))
    }
}
