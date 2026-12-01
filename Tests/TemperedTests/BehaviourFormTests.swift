import XCTest
@testable import Tempered

/// Ticket 16's form derivation: the controls a behaviour's form gets come from the
/// keyboard's own `ConfigSchema`, and every refusal is the schema's own bound.
///
/// The point of these tests is the *genericity*. A form hard-coded to the fork's
/// two behaviour families would pass a test that asserted "hold-tap has seven
/// fields"; what makes the derivation real is that an invented field and an
/// invented kind render without touching a line of client code, and that not one
/// field name appears outside the assertions.
final class BehaviourFormTests: XCTestCase {
    // MARK: - Criterion 1: the hold-tap form comes from the reported schema

    func testAHoldTapFormIsDerivedFromTheReportedSchema() {
        let form = BehaviourForm(reported: TemperCustomBehaviourKind.holdTap.reportedBehaviour)

        XCTAssertEqual(form.kind, "hold-tap")
        XCTAssertEqual(
            form.fields.map(\.key),
            [
                "tapping_term_ms",
                "quick_tap_ms",
                "require_prior_idle_ms",
                "flavor",
                "hold_trigger_on_release",
                "retro_tap",
                "hold_trigger_key_positions",
            ],
            "the descriptor's field order, which the form renders in"
        )

        // Tapping term and quick tap: bounded integers, seeded from the pool node.
        XCTAssertEqual(form["tapping_term_ms"]?.control, .integer(min: 0, max: 5000))
        XCTAssertEqual(form["tapping_term_ms"]?.value, .integer(200))
        XCTAssertEqual(form["tapping_term_ms"]?.label, "Tapping term (ms)")
        XCTAssertEqual(form["quick_tap_ms"]?.control, .integer(min: 0, max: 5000))
        XCTAssertEqual(form["quick_tap_ms"]?.value, .integer(0))

        // Prior idle, with the −1 floor visible rather than clamped away.
        XCTAssertEqual(form["require_prior_idle_ms"]?.control, .integer(min: -1, max: 5000))
        XCTAssertEqual(form["require_prior_idle_ms"]?.hint, "Range -1…5000")
        XCTAssertEqual(form["require_prior_idle_ms"]?.label, "Require prior idle (ms)")

        // Flavor: four named options, by index.
        XCTAssertEqual(
            form["flavor"]?.control,
            .choice(names: ["hold-preferred", "balanced", "tap-preferred", "tap-unless-interrupted"])
        )
        XCTAssertEqual(form["flavor"]?.value, .choice(index: 1), "the pool node sets balanced")

        // Both boolean switches.
        XCTAssertEqual(form["hold_trigger_on_release"]?.control, .toggle)
        XCTAssertEqual(form["hold_trigger_on_release"]?.label, "Hold trigger on release")
        XCTAssertEqual(form["hold_trigger_on_release"]?.value, .toggle(false))
        XCTAssertEqual(form["retro_tap"]?.control, .toggle)
        XCTAssertEqual(form["retro_tap"]?.value, .toggle(false))

        // The trigger positions, capped at the wire array's 32.
        XCTAssertEqual(form["hold_trigger_key_positions"]?.control, .keyPositions(max: 32))
        XCTAssertEqual(form["hold_trigger_key_positions"]?.value, .keyPositions([]))

        XCTAssertTrue(form.isValid, "an untouched form is inside its schema")
        XCTAssertEqual(form.issues, [])
    }

    // MARK: - Criterion 2: the sticky-key form

    func testAStickyKeyFormIsDerivedFromItsSchema() {
        let form = BehaviourForm(reported: TemperCustomBehaviourKind.stickyKey.reportedBehaviour)

        XCTAssertEqual(form.kind, "sticky-key")
        XCTAssertEqual(
            form.fields.map(\.key),
            ["release_after_ms", "quick_release", "lazy", "ignore_modifiers"]
        )
        XCTAssertEqual(form["release_after_ms"]?.label, "Release after (ms)")
        XCTAssertEqual(form["release_after_ms"]?.control, .integer(min: 0, max: 5000))
        XCTAssertEqual(form["release_after_ms"]?.value, .integer(1000), "the pool node seeds 1000 ms")

        for (key, label) in [
            ("quick_release", "Quick release"),
            ("lazy", "Lazy"),
            ("ignore_modifiers", "Ignore modifiers"),
        ] {
            XCTAssertEqual(form[key]?.label, label)
            XCTAssertEqual(form[key]?.control, .toggle)
            XCTAssertEqual(form[key]?.value, .toggle(false))
        }
        XCTAssertTrue(form.isValid)
    }

    // MARK: - The generic-field proof

    func testANewSchemaFieldRendersWithoutCodeChanges() {
        // A driver grows a field. Nothing in the client changes: the form must
        // simply have one more control, of the type the schema names.
        var reported = TemperCustomBehaviourKind.holdTap.reportedBehaviour
        reported.config.append(
            .reported(
                key: "debounce_ms",
                label: "Debounce (ms)",
                value: .integer(7),
                schema: .integer(min: 0, max: 50)
            )
        )
        reported.config.append(
            .reported(
                key: "chord_mode",
                label: "Chord mode",
                value: .choice(0),
                schema: .choice(["none", "chorded"])
            )
        )
        reported.config.append(
            .reported(
                key: "eager",
                label: "Eager",
                value: .toggle(true),
                schema: .toggle
            )
        )

        var form = BehaviourForm(reported: reported)

        XCTAssertEqual(form.fields.count, 10, "seven reported fields plus the three the driver grew")
        XCTAssertEqual(form["debounce_ms"]?.control, .integer(min: 0, max: 50))
        XCTAssertEqual(form["debounce_ms"]?.label, "Debounce (ms)")
        XCTAssertEqual(form["debounce_ms"]?.value, .integer(7))
        XCTAssertEqual(form["chord_mode"]?.control, .choice(names: ["none", "chorded"]))
        XCTAssertEqual(form["eager"]?.control, .toggle)
        XCTAssertEqual(form["eager"]?.value, .toggle(true))

        // And it round-trips: the new field is written like any other, under the
        // key the driver named.
        form.setInteger("debounce_ms", 42)
        form.setToggle("eager", false)
        let written = form.configFields()
        XCTAssertEqual(written.first { $0.key == "debounce_ms" }?.value.v, .intValue(42))
        XCTAssertEqual(written.first { $0.key == "eager" }?.value.v, .boolValue(false))
    }

    func testAnInventedKindRendersItsOwnFieldsGenerically() {
        // A behaviour family this client has never heard of, with a schema no
        // driver in this repository registers. If any per-kind table existed, this
        // form would be empty.
        let reported = Zmk_Behaviors_CustomBehavior.with {
            $0.id = 99
            $0.displayName = "Mod-morph thing"
            $0.kind = "mod-morph"
            $0.config = [
                .reported(
                    key: "mods",
                    label: "Modifiers",
                    value: .integer(1),
                    schema: .integer(min: 0, max: 31)
                ),
                .reported(
                    key: "kept_mods",
                    label: "Kept modifiers",
                    value: .integer(0),
                    schema: .integer(min: 0, max: 31)
                ),
            ]
        }

        let form = BehaviourForm(reported: reported)

        XCTAssertEqual(form.kind, "mod-morph")
        XCTAssertEqual(form.displayName, "Mod-morph thing")
        XCTAssertEqual(form.fields.map(\.key), ["mods", "kept_mods"])
        XCTAssertEqual(form["mods"]?.control, .integer(min: 0, max: 31))
        XCTAssertEqual(form["mods"]?.value, .integer(1))
        XCTAssertEqual(form["kept_mods"]?.label, "Kept modifiers")
    }

    // MARK: - Criterion 1's floor: require_prior_idle_ms may be −1

    func testPriorIdleAcceptsMinusOneAndRefusesBelowIt() {
        var form = BehaviourForm(reported: TemperCustomBehaviourKind.holdTap.reportedBehaviour)

        form.setInteger("require_prior_idle_ms", -1)
        XCTAssertTrue(form.isValid, "-1 is the driver's floor: it means disabled")
        XCTAssertNil(form["require_prior_idle_ms"]?.issue())
        XCTAssertEqual(
            form["require_prior_idle_ms"]?.value,
            .integer(-1),
            "the floor is stored as sent, never clamped up to 0"
        )
        XCTAssertEqual(
            form.configFields().first { $0.key == "require_prior_idle_ms" }?.value.v,
            .intValue(-1),
            "and it is what goes on the wire"
        )

        form.setInteger("require_prior_idle_ms", -2)
        XCTAssertEqual(form.issues.map(\.key), ["require_prior_idle_ms"])
        XCTAssertEqual(form.issues.first?.reason, .belowMinimum(-1))
        XCTAssertEqual(
            form.issues.first?.message,
            "Require prior idle (ms) must be at least -1."
        )
        XCTAssertFalse(form.isValid)
    }

    func testAnIntegerOutsideItsRangeIsRefusedWithTheSchemasOwnBound() {
        var form = BehaviourForm(reported: TemperCustomBehaviourKind.holdTap.reportedBehaviour)

        form.setInteger("tapping_term_ms", 5001)
        XCTAssertEqual(form.issues.first?.reason, .aboveMaximum(5000))
        XCTAssertEqual(form.issues.first?.message, "Tapping term (ms) must be at most 5000.")

        form.setInteger("tapping_term_ms", -1)
        XCTAssertEqual(form.issues.first?.reason, .belowMinimum(0))
        XCTAssertEqual(form.issues.first?.message, "Tapping term (ms) must be at least 0.")

        form.setInteger("tapping_term_ms", 0)
        XCTAssertTrue(form.isValid)
    }

    func testAnEnumIndexBeyondTheReportedNamesIsRefused() {
        var form = BehaviourForm(reported: TemperCustomBehaviourKind.holdTap.reportedBehaviour)

        form.setChoice("flavor", index: 3)
        XCTAssertTrue(form.isValid, "the fourth option exists")

        form.setChoice("flavor", index: 4)
        XCTAssertEqual(form.issues.first?.reason, .notOneOfTheListedOptions(count: 4))
        XCTAssertEqual(
            form.issues.first?.message,
            "Flavor is not one of the 4 options the keyboard reported."
        )
    }

    // MARK: - Criterion 6: the 32-position cap

    func testPositionsBeyondTheCapAreRefusedWithAClearMessage() {
        var form = BehaviourForm(reported: TemperCustomBehaviourKind.holdTap.reportedBehaviour)

        form.setPositions("hold_trigger_key_positions", Array(0..<32).map(UInt32.init))
        XCTAssertTrue(form.isValid, "32 positions are the cap and are allowed")

        form.setPositions("hold_trigger_key_positions", Array(0..<33).map(UInt32.init))
        XCTAssertEqual(
            form.issues.first?.reason,
            .tooManyPositions(limit: 32, given: 33)
        )
        XCTAssertEqual(
            form.issues.first?.message,
            "Hold trigger key positions accepts at most 32 key positions; 33 were given."
        )
        XCTAssertFalse(form.isValid, "the refusal happens before anything reaches the wire")
    }

    func testASchemaPositionMaxAboveTheWireCapacityIsCappedAtThirtyTwo() {
        // The wire array is 32 long whatever a keyboard claims, so a schema asking
        // for more cannot be honoured and asking for less is honoured.
        XCTAssertEqual(BehaviourForm.positionCapacity(reported: 64), 32)
        XCTAssertEqual(BehaviourForm.positionCapacity(reported: 33), 32)
        XCTAssertEqual(BehaviourForm.positionCapacity(reported: 8), 8)
        XCTAssertEqual(
            BehaviourForm.positionCapacity(reported: 0),
            32,
            "proto3's unset default is not a claim that no positions are allowed"
        )

        let invented = Zmk_Behaviors_CustomBehavior.with {
            $0.kind = "hold-tap"
            $0.config = [
                .reported(
                    key: "hold_trigger_key_positions",
                    label: "Hold trigger key positions",
                    value: .positions([]),
                    schema: .positions(max: 64)
                )
            ]
        }
        let form = BehaviourForm(reported: invented)
        XCTAssertEqual(form["hold_trigger_key_positions"]?.control, .keyPositions(max: 32))
    }

    // MARK: - Criterion 4: sub-bindings are read-only

    func testABehaviourReferenceFieldIsReadOnlyAndNeverWritten() {
        var reported = TemperCustomBehaviourKind.holdTap.reportedBehaviour
        reported.config.append(
            .reported(
                key: "hold_binding",
                label: "Hold binding",
                value: .behaviourReference(3),
                schema: .behaviourReference
            )
        )

        let form = BehaviourForm(reported: reported)
        let field = form["hold_binding"]

        XCTAssertEqual(field?.control, .readOnly(.behaviourReference))
        XCTAssertEqual(field?.isEditable, false)
        XCTAssertEqual(field?.hint, "A sub-binding: the keyboard does not let it be edited here.")
        XCTAssertNil(field?.issue(), "a read-only field can never make the form unwritable")
        XCTAssertFalse(form.writableFields.contains { $0.key == "hold_binding" })
        XCTAssertFalse(
            form.configFields().contains { $0.key == "hold_binding" },
            "the firmware has no request that writes a sub-binding, so one is never sent"
        )
    }

    func testAValueOfTheWrongShapeRendersReadOnlyRatherThanBeingCorrupted() {
        // A schema that says integer with a value that is not one: rendering an
        // editor would put a wrong value on the wire on the next save, so the
        // field is shown and excluded from the write instead.
        let reported = Zmk_Behaviors_CustomBehavior.with {
            $0.kind = "hold-tap"
            $0.config = [
                .reported(
                    key: "tapping_term_ms",
                    label: "Tapping term (ms)",
                    value: .toggle(true),
                    schema: .integer(min: 0, max: 5000)
                )
            ]
        }

        let form = BehaviourForm(reported: reported)
        XCTAssertEqual(form["tapping_term_ms"]?.control, .readOnly(.unrecognisedValue))
        XCTAssertTrue(form.configFields().isEmpty)
        XCTAssertTrue(form.isValid)
    }

    func testAnEnumSchemaWithNoNamesIsNotRenderedAsAPicker() {
        let reported = Zmk_Behaviors_CustomBehavior.with {
            $0.kind = "hold-tap"
            $0.config = [
                .reported(key: "flavor", label: "Flavor", value: .choice(0), schema: .choice([]))
            ]
        }
        let form = BehaviourForm(reported: reported)
        XCTAssertEqual(form["flavor"]?.control, .readOnly(.noOptionsReported))
    }

    func testAFieldWithNoSchemaAtAllIsNotRenderedAsAnEditor() {
        let reported = Zmk_Behaviors_CustomBehavior.with {
            $0.kind = "hold-tap"
            $0.config = [.with { $0.key = "mystery"; $0.displayName = "Mystery" }]
        }
        let form = BehaviourForm(reported: reported)
        XCTAssertEqual(form["mystery"]?.control, .readOnly(.unrecognisedValue))
        XCTAssertTrue(form.configFields().isEmpty)
    }

    // MARK: - What the write carries

    func testTheFormSendsOnlyTheFieldsThatChanged() {
        var form = BehaviourForm(reported: TemperCustomBehaviourKind.holdTap.reportedBehaviour)
        XCTAssertTrue(
            form.configFields().isEmpty,
            "an untouched form writes nothing: behaviors.proto's config on a set is the *edited* fields"
        )

        form.setInteger("tapping_term_ms", 250)
        let written = form.configFields()
        XCTAssertEqual(written.map(\.key), ["tapping_term_ms"])
        XCTAssertEqual(written.first?.value.v, .intValue(250))
        XCTAssertEqual(
            written.first?.schema.s,
            nil,
            "behaviors.proto: schema is response-only on a set, so it is not echoed back"
        )
        XCTAssertEqual(
            written.first?.displayName,
            "",
            "the display name is response-only too; the instance name travels in its own field"
        )

        form.setInteger("tapping_term_ms", 200)
        XCTAssertTrue(
            form.configFields().isEmpty,
            "a value put back to what the keyboard reported is not a change"
        )
    }

    func testAFormWithNoReportWritesEveryEditableField() {
        // A form built without a report — an invented fixture, not a keyboard
        // answer — has nothing to diff against, so it writes everything editable.
        let form = BehaviourForm(
            kind: "invented",
            displayName: "Invented",
            fields: [
                BehaviourFormField(
                    key: "a",
                    label: "A",
                    control: .integer(min: 0, max: 9),
                    value: .integer(1)
                ),
                BehaviourFormField(
                    key: "b",
                    label: "B",
                    control: .readOnly(.behaviourReference),
                    value: .behaviourReference(2)
                ),
            ]
        )
        XCTAssertEqual(form.configFields().map(\.key), ["a"])
    }

    func testTheFormRendersADuplicateKeyOnce() {
        var reported = TemperCustomBehaviourKind.holdTap.reportedBehaviour
        reported.config.append(
            .reported(
                key: "tapping_term_ms",
                label: "Tapping term, again",
                value: .integer(999),
                schema: .integer(min: 0, max: 5000)
            )
        )

        let form = BehaviourForm(reported: reported)
        XCTAssertEqual(
            form.fields.count,
            7,
            "the firmware matches each field by key, so a repeat can only write one slot"
        )
        XCTAssertEqual(form["tapping_term_ms"]?.label, "Tapping term (ms)", "the first report wins")
        XCTAssertEqual(form["tapping_term_ms"]?.value, .integer(200))
    }

    func testAnEditAimedAtAControlOfAnotherShapeIsIgnored() {
        var form = BehaviourForm(reported: TemperCustomBehaviourKind.holdTap.reportedBehaviour)
        form.setInteger("flavor", 3)
        XCTAssertEqual(form["flavor"]?.value, .choice(index: 1), "an integer cannot be a picker's value")
        form.setToggle("tapping_term_ms", true)
        XCTAssertEqual(form["tapping_term_ms"]?.value, .integer(200))
    }

    func testABehaviourWithNoConfigFieldsRendersAnEmptyForm() {
        let reported = Zmk_Behaviors_CustomBehavior.with {
            $0.kind = "none"
            $0.displayName = "None"
        }
        let form = BehaviourForm(reported: reported)
        XCTAssertTrue(form.fields.isEmpty)
        XCTAssertTrue(form.isValid)
        XCTAssertTrue(form.configFields().isEmpty)
    }

    // MARK: - Position lists

    func testPositionListsParseTolerantlyAndFormatCanonically() {
        XCTAssertEqual(BehaviourPositionList.parse("3, 12,27"), [3, 12, 27])
        XCTAssertEqual(BehaviourPositionList.parse("  3 12 ;27 "), [3, 12, 27])
        XCTAssertEqual(BehaviourPositionList.parse(""), [])
        XCTAssertNil(BehaviourPositionList.parse("3, x"))
        XCTAssertNil(BehaviourPositionList.parse("-1"))
        XCTAssertEqual(BehaviourPositionList.format([3, 12, 27]), "3, 12, 27")
        XCTAssertEqual(BehaviourPositionList.format([]), "")
    }
}
