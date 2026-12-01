import XCTest
@testable import Tempered

/// Proves the Synthetic Device serves the Temper's runtime-behaviour pool the way
/// the fork firmware does: twelve spare slots reported as one **total**, claimed
/// instances carrying their own `kind` and the driver's `ConfigSchema`, and the
/// firmware's own refusals — NO_SPACE, NOT_FOUND, INVALID_PARAMETERS.
///
/// The schema asserted here is the driver's, field for field
/// (`ht_fields`/`ht_descriptor` in `app/src/behaviors/behavior_hold_tap.c`,
/// `sk_fields`/`sk_descriptor` in `behavior_sticky_key.c` at the pin
/// `temper-case-and-config/config/west.yml` names), because ticket 16 generates
/// its forms from it: a fixture that invented a field or a range would build a
/// form the keyboard cannot accept.
///
/// Ticket 16 builds its route on exactly these replies.
final class SyntheticDeviceCustomBehaviourTests: XCTestCase {
    // MARK: - The pool's shape

    func testAFreshTemperReportsTwelveUnclaimedSlotsInTotal() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let probe = await harness.client.probedCapabilities()
        XCTAssertEqual(probe?.customBehaviors, .supported, "the fork answers the probe")

        let pool = try await harness.getCustomBehaviors()
        XCTAssertEqual(
            pool.max,
            12,
            "the count of zmk_behavior_runtime_slot entries: 8 hold-taps + 4 sticky keys"
        )
        XCTAssertTrue(
            pool.behaviors.isEmpty,
            "every slot boots unclaimed, so there is nothing to list yet"
        )

        let slots = await harness.session.device.customBehaviours
        XCTAssertEqual(slots.count, 12)
        XCTAssertEqual(slots.filter { $0.kind == .holdTap }.count, 8)
        XCTAssertEqual(slots.filter { $0.kind == .stickyKey }.count, 4)
        XCTAssertTrue(slots.allSatisfy { !$0.isClaimed }, "the pool declares no factory-active node")
    }

    func testTheReportedTotalIsNotPreSplitButThePerKindAvailabilityIsDerivable() async throws {
        // The wire carries ONE number (`max`) and no partition: the firmware
        // reports `STRUCT_SECTION_COUNT` and lists claimed slots with their kind.
        // So per-kind availability is the client's arithmetic, and this test is
        // that arithmetic, spelled out — total 12, 8 hold-tap / 4 sticky.
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let initial = try await harness.getCustomBehaviors()
        XCTAssertEqual(initial.max, 12, "the total, as the firmware reports it")
        XCTAssertEqual(
            TemperForkPool.customBehaviourKinds.map(\.spareCount),
            [8, 4],
            "the partition the client's Temper profile carries, which the wire does not"
        )

        // One of each, so the two counts cannot be confused with each other.
        let holdTap = try await claim(harness, .holdTap, named: "Home-row A")
        let sticky = try await claim(harness, .stickyKey, named: "Sticky Shift")
        XCTAssertNotEqual(holdTap.id, sticky.id)

        let afterOneEach = try await harness.getCustomBehaviors()
        XCTAssertEqual(afterOneEach.max, 12, "claiming a slot does not change the pool's size")
        XCTAssertEqual(afterOneEach.behaviors.count, 2)

        let freeHoldTaps = 8 - afterOneEach.behaviors.filter { $0.kind == "hold-tap" }.count
        let freeStickyKeys = 4 - afterOneEach.behaviors.filter { $0.kind == "sticky-key" }.count
        XCTAssertEqual(freeHoldTaps, 7)
        XCTAssertEqual(freeStickyKeys, 3)
        XCTAssertEqual(
            freeHoldTaps + freeStickyKeys,
            Int(afterOneEach.max) - afterOneEach.behaviors.count,
            "the per-kind figures add up to the total the device reports"
        )

        // Exhaust the hold-taps: the per-kind figure is what decides NO_SPACE, not
        // the total, because three slots are still free and none of them is a
        // hold-tap.
        for spare in 2...8 {
            _ = try await claim(harness, .holdTap, named: "Hold-tap \(spare)")
        }
        let exhausted = try await harness.addCustomBehavior(kind: "hold-tap", displayName: "One too many")
        guard case .err(let code) = exhausted.result else {
            return XCTFail("eight claimed hold-taps leave no ninth spare")
        }
        XCTAssertEqual(code, .addCustomBehaviorErrNoSpace)

        let stillRoom = try await harness.getCustomBehaviors()
        XCTAssertEqual(
            stillRoom.behaviors.filter { $0.kind == "sticky-key" }.count,
            1,
            "the pool is not full — only the hold-tap spares are"
        )
        XCTAssertEqual(
            Int(stillRoom.max) - stillRoom.behaviors.count,
            3,
            "three slots remain, which is why counting down from the total alone would be wrong"
        )

        // And a sticky key is still claimable, proving the refusal above was
        // per-kind rather than a full pool.
        _ = try await claim(harness, .stickyKey, named: "Sticky Ctrl")
    }

    // MARK: - The reported schema

    func testTheHoldTapSchemaCarriesEveryFieldTheDriverRegisters() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let holdTap = try await claim(harness, .holdTap, named: "Home-row A")

        XCTAssertEqual(holdTap.kind, "hold-tap")
        XCTAssertEqual(
            holdTap.config.map(\.key),
            [
                "tapping_term_ms",
                "quick_tap_ms",
                "require_prior_idle_ms",
                "flavor",
                "hold_trigger_on_release",
                "retro_tap",
                "hold_trigger_key_positions",
            ],
            "the descriptor's field order, which a form renders in"
        )
        XCTAssertEqual(holdTap.config.map(\.displayName).first, "Tapping term (ms)")

        // tapping term: 0…5000, seeded 200 by the pool node.
        let tappingTerm = try XCTUnwrap(holdTap.config.first { $0.key == "tapping_term_ms" })
        XCTAssertEqual(tappingTerm.schema.s, .intRange(.with { $0.min = 0; $0.max = 5000 }))
        XCTAssertEqual(tappingTerm.value.v, .intValue(200))

        let quickTap = try XCTUnwrap(holdTap.config.first { $0.key == "quick_tap_ms" })
        XCTAssertEqual(quickTap.schema.s, .intRange(.with { $0.min = 0; $0.max = 5000 }))
        XCTAssertEqual(quickTap.value.v, .intValue(0))

        // The −1 floor: expressible in the schema, and the reason the client must
        // not clamp prior-idle at zero.
        let priorIdle = try XCTUnwrap(holdTap.config.first { $0.key == "require_prior_idle_ms" })
        XCTAssertEqual(priorIdle.displayName, "Require prior idle (ms)")
        XCTAssertEqual(
            priorIdle.schema.s,
            .intRange(.with { $0.min = -1; $0.max = 5000 }),
            "the driver's int_min is -1, meaning disabled"
        )
        XCTAssertEqual(priorIdle.value.v, .intValue(0))

        let flavor = try XCTUnwrap(holdTap.config.first { $0.key == "flavor" })
        XCTAssertEqual(
            flavor.schema.s,
            .enumOptions(.with {
                $0.names = ["hold-preferred", "balanced", "tap-preferred", "tap-unless-interrupted"]
            })
        )
        XCTAssertEqual(flavor.value.v, .enumValue(1), "the pool node sets flavor = \"balanced\"")

        let holdTriggerOnRelease = try XCTUnwrap(
            holdTap.config.first { $0.key == "hold_trigger_on_release" }
        )
        XCTAssertEqual(holdTriggerOnRelease.displayName, "Hold trigger on release")
        XCTAssertEqual(holdTriggerOnRelease.schema.s, .boolSchema(.init()))
        XCTAssertEqual(holdTriggerOnRelease.value.v, .boolValue(false))

        let retroTap = try XCTUnwrap(holdTap.config.first { $0.key == "retro_tap" })
        XCTAssertEqual(retroTap.schema.s, .boolSchema(.init()))
        XCTAssertEqual(retroTap.value.v, .boolValue(false))

        let positions = try XCTUnwrap(holdTap.config.first { $0.key == "hold_trigger_key_positions" })
        XCTAssertEqual(
            positions.schema.s,
            .positions(.with { $0.max = 32 }),
            "ZMK_BEHAVIOR_RUNTIME_POSITIONS_MAX: the cap ticket 16's picker must respect"
        )
        XCTAssertEqual(positions.value.v, .positions(.init()), "a fresh spare has no trigger positions")
    }

    func testTheStickyKeySchemaCarriesItsFourFields() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let sticky = try await claim(harness, .stickyKey, named: "Sticky Shift")

        XCTAssertEqual(sticky.kind, "sticky-key")
        XCTAssertEqual(
            sticky.config.map(\.key),
            ["release_after_ms", "quick_release", "lazy", "ignore_modifiers"]
        )

        let releaseAfter = try XCTUnwrap(sticky.config.first { $0.key == "release_after_ms" })
        XCTAssertEqual(releaseAfter.displayName, "Release after (ms)")
        XCTAssertEqual(releaseAfter.schema.s, .intRange(.with { $0.min = 0; $0.max = 5000 }))
        XCTAssertEqual(releaseAfter.value.v, .intValue(1000), "the pool node seeds 1000 ms")

        for (key, name) in [
            ("quick_release", "Quick release"),
            ("lazy", "Lazy"),
            ("ignore_modifiers", "Ignore modifiers"),
        ] {
            let field = try XCTUnwrap(sticky.config.first { $0.key == key }, "\(key) is in the schema")
            XCTAssertEqual(field.displayName, name)
            XCTAssertEqual(field.schema.s, .boolSchema(.init()))
            XCTAssertEqual(field.value.v, .boolValue(false))
        }
    }

    // MARK: - Fidelity: what the firmware ignores and what it refuses

    func testAnUnknownConfigKeyIsSilentlyIgnoredAndNotStored() async throws {
        // The firmware's `set_custom_behavior` matches every incoming field against
        // the kind's descriptor and skips unknown keys in BOTH passes — a
        // forward-compatibility decision, not an oversight. So a field the device
        // has never heard of is neither stored nor refused, and must not take the
        // rest of the request down with it.
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let holdTap = try await claim(harness, .holdTap, named: "Home-row A")

        let result = try await harness.setCustomBehavior(
            id: holdTap.id,
            config: [
                intField("tapping_term_ms", 175),
                intField("warp_drive_rpm", 9000),
                boolField("retro_tap", true),
            ]
        )
        XCTAssertEqual(result, .setCustomBehaviorRespOk, "an unknown key is not an error")

        let reloaded = try await readBack(harness, id: holdTap.id)
        XCTAssertEqual(
            reloaded.config.map(\.key),
            holdTap.config.map(\.key),
            "the reported schema is the device's, and no invented field was added"
        )
        XCTAssertNil(
            reloaded.config.first { $0.key == "warp_drive_rpm" },
            "an unknown key is dropped, not echoed back as a stored field"
        )
        XCTAssertEqual(
            field(reloaded, "tapping_term_ms")?.value.v,
            .intValue(175),
            "the known field in the same request still applied"
        )
        XCTAssertEqual(field(reloaded, "retro_tap")?.value.v, .boolValue(true))
    }

    func testAConfigValueOutsideItsSchemaIsRefusedAtomically() async throws {
        // The mirror image of the combos gap, and worth pinning precisely because
        // it is the opposite: the firmware DOES bound a runtime behaviour's config
        // against the descriptor (`config_field_valid`), so the device refuses
        // rather than stores, and refuses before applying any of the request.
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        let holdTap = try await claim(harness, .holdTap, named: "Home-row A")

        let tooSlow = try await harness.setCustomBehavior(
            id: holdTap.id,
            config: [intField("tapping_term_ms", 175), intField("quick_tap_ms", 5001),]
        )
        XCTAssertEqual(tooSlow, .setCustomBehaviorRespInvalidParameters)
        let afterTooSlow = try await readBack(harness, id: holdTap.id)
        XCTAssertEqual(
            field(afterTooSlow, "tapping_term_ms")?.value.v,
            .intValue(200),
            "the valid field in a refused request was not applied: validate-then-apply, not half-applied"
        )

        // Below the −1 floor: -2 is out of range even though -1 is not.
        try await assertSetCustomBehavior(
            harness,
            id: holdTap.id,
            config: [intField("require_prior_idle_ms", -2)],
            is: .setCustomBehaviorRespInvalidParameters
        )
        try await assertSetCustomBehavior(
            harness,
            id: holdTap.id,
            config: [intField("require_prior_idle_ms", -1)],
            is: .setCustomBehaviorRespOk,
            "the floor itself is expressible, which is the whole point of -1"
        )

        // An enum index past the end of the names list.
        try await assertSetCustomBehavior(
            harness,
            id: holdTap.id,
            config: [enumField("flavor", 4)],
            is: .setCustomBehaviorRespInvalidParameters
        )

        // More trigger positions than the schema's max.
        try await assertSetCustomBehavior(
            harness,
            id: holdTap.id,
            config: [positionsField("hold_trigger_key_positions", Array(0..<33))],
            is: .setCustomBehaviorRespInvalidParameters
        )
        try await assertSetCustomBehavior(
            harness,
            id: holdTap.id,
            config: [positionsField("hold_trigger_key_positions", Array(0..<32))],
            is: .setCustomBehaviorRespOk,
            "exactly the cap is allowed"
        )

        // A value of the wrong type for the field.
        try await assertSetCustomBehavior(
            harness,
            id: holdTap.id,
            config: [boolField("tapping_term_ms", true)],
            is: .setCustomBehaviorRespInvalidParameters
        )
    }

    func testAddValidatesTheSeedConfigBeforeClaimingAnything() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let refused = try await harness.addCustomBehavior(
            kind: "hold-tap",
            displayName: "Never created",
            config: [intField("tapping_term_ms", 9999)]
        )
        guard case .err(let code) = refused.result else {
            return XCTFail("a seed outside the schema cannot be applied")
        }
        XCTAssertEqual(code, .addCustomBehaviorErrInvalidParameters)

        let slots = await harness.session.device.customBehaviours
        XCTAssertTrue(slots.allSatisfy { !$0.isClaimed }, "no slot was claimed by a refused add")
        let afterRefusal = try await harness.getCustomBehaviors()
        XCTAssertTrue(afterRefusal.behaviors.isEmpty)
    }

    func testAnUnknownKindAnswersNoSpaceNotInvalidParameters() async throws {
        // `behaviors.proto` says an unknown `kind` should be INVALID_PARAMETERS;
        // the firmware's loop finds no matching slot and answers NO_SPACE. The
        // fixture follows the firmware, so a client cannot be built against an
        // error code the keyboard never sends.
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let refused = try await harness.addCustomBehavior(kind: "tap-dance", displayName: "Nope")
        guard case .err(let code) = refused.result else {
            return XCTFail("no pool holds a tap-dance spare")
        }
        XCTAssertEqual(code, .addCustomBehaviorErrNoSpace)
    }

    // MARK: - Claiming, listing and freeing

    func testAClaimedBehaviourBecomesARealBehaviourAndItsDetailsShowItsSubBinding() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let before = try await harness.client.listAllBehaviors()
        XCTAssertEqual(
            before,
            TemperProfile.behaviours.map(\.localID),
            "unclaimed spares are hidden: they are not yet anything a key can bind"
        )

        let holdTap = try await claim(harness, .holdTap, named: "Home-row A")

        let after = try await harness.client.listAllBehaviors()
        XCTAssertEqual(after, before + [holdTap.id], "claiming makes the slot selectable")

        let details = try await harness.client.getBehaviorDetails(id: holdTap.id)
        XCTAssertEqual(details.displayName, "Home-row A", "a claimed slot shows its user-given name")
        XCTAssertEqual(
            details.metadata.count,
            1,
            "the metadata comes from the `&kp` the slot wraps, not from an invented shape"
        )
        let set = try XCTUnwrap(details.metadata.first)
        XCTAssertEqual(set.param1.first?.hidUsage.keyboardMax, 0xE7, "hold cell takes a keycode")
        XCTAssertEqual(set.param2.first?.hidUsage.keyboardMax, 0xE7, "tap cell takes a keycode")

        // A sticky key wraps `&kp` too, but its binding has a single cell.
        let sticky = try await claim(harness, .stickyKey, named: "Sticky Shift")
        let stickyDetails = try await harness.client.getBehaviorDetails(id: sticky.id)
        XCTAssertEqual(stickyDetails.displayName, "Sticky Shift")
        let stickySet = try XCTUnwrap(stickyDetails.metadata.first)
        XCTAssertEqual(stickySet.param1.first?.hidUsage.keyboardMax, 0xE7)
        XCTAssertTrue(stickySet.param2.isEmpty, "a sticky key takes no second parameter")

        // Removing it takes it back out of the list.
        let removed = try await harness.removeCustomBehavior(id: holdTap.id)
        guard case .ok = removed.result else {
            return XCTFail("a claimed slot can be freed")
        }
        let listedAfterRemoval = try await harness.client.listAllBehaviors()
        XCTAssertEqual(listedAfterRemoval, before + [sticky.id])
        let poolAfterRemoval = try await harness.getCustomBehaviors()
        XCTAssertEqual(
            poolAfterRemoval.behaviors.map(\.id),
            [sticky.id],
            "a freed slot disappears from the pool listing"
        )
    }

    func testRemoveAnswersNotFoundForASpareAndForAnIDThePoolDoesNotHave() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        // An unclaimed spare is a real slot with a real id, but it is not a
        // claimed behaviour, so there is nothing to remove.
        let slots = await harness.session.device.customBehaviours
        let spare = try XCTUnwrap(slots.first)
        let onSpare = try await harness.removeCustomBehavior(id: spare.id)
        guard case .err(let onSpareCode) = onSpare.result else {
            return XCTFail("an unclaimed spare is not a behaviour to delete")
        }
        XCTAssertEqual(onSpareCode, .removeCustomBehaviorErrNotFound)

        let onUnknown = try await harness.removeCustomBehavior(id: 4242)
        guard case .err(let onUnknownCode) = onUnknown.result else {
            return XCTFail("no slot has that id")
        }
        XCTAssertEqual(onUnknownCode, .removeCustomBehaviorErrNotFound)
    }

    func testAFreedSlotIsReusableAndKeepsItsId() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let first = try await claim(harness, .holdTap, named: "First")
        _ = try await harness.removeCustomBehavior(id: first.id)
        let second = try await claim(harness, .holdTap, named: "Second")

        XCTAssertEqual(
            second.id,
            first.id,
            "add claims the first free spare of the kind, so the freed slot comes back"
        )
        XCTAssertEqual(
            second.displayName,
            "Second",
            "a fresh claim reseeds the name rather than inheriting the deleted one"
        )
        let slots = await harness.session.device.customBehaviours
        XCTAssertEqual(
            slots.filter { $0.kind == .holdTap && $0.isClaimed }.count,
            1,
            "one hold-tap is claimed, not two"
        )
    }

    // MARK: - Round-trip and unsaved changes

    func testACustomBehaviourRoundTripsOverTheWire() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        // Create with a seed config, which is the flow ticket 16's "new
        // hold-tap" uses.
        let created = try await harness.addCustomBehavior(
            kind: "hold-tap",
            displayName: "Home-row A",
            config: [intField("tapping_term_ms", 220)]
        )
        guard case .ok(let claimed) = created.result else {
            return XCTFail("the pool has spare hold-taps")
        }
        XCTAssertEqual(field(claimed.behavior, "tapping_term_ms")?.value.v, .intValue(220))
        XCTAssertEqual(
            field(claimed.behavior, "quick_tap_ms")?.value.v,
            .intValue(0),
            "omitted fields keep their devicetree defaults"
        )

        // Edit in place: a value and the name.
        let set = try await harness.setCustomBehavior(
            id: claimed.id,
            config: [
                intField("tapping_term_ms", 180),
                intField("require_prior_idle_ms", -1),
                enumField("flavor", 2),
                boolField("retro_tap", true),
            ],
            displayName: "Home-row Home"
        )
        XCTAssertEqual(set, .setCustomBehaviorRespOk)

        let reloaded = try await readBack(harness, id: claimed.id)
        XCTAssertEqual(reloaded.displayName, "Home-row Home")
        XCTAssertEqual(field(reloaded, "tapping_term_ms")?.value.v, .intValue(180))
        XCTAssertEqual(field(reloaded, "require_prior_idle_ms")?.value.v, .intValue(-1))
        XCTAssertEqual(field(reloaded, "flavor")?.value.v, .enumValue(2))
        XCTAssertEqual(field(reloaded, "retro_tap")?.value.v, .boolValue(true))
        XCTAssertEqual(
            field(reloaded, "hold_trigger_on_release")?.value.v,
            .boolValue(false),
            "a field the edit did not mention is untouched"
        )
    }

    func testSettingASpareByItsIDIsAcceptedAndStoredInvisibly() async throws {
        // A faithful quirk: `find_runtime_slot` looks a slot up by local_id
        // without checking whether it is claimed, so a write aimed at an
        // unclaimed spare answers OK and stores config nothing lists. Only an id
        // that is no pool slot at all is NOT_FOUND.
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let slots = await harness.session.device.customBehaviours
        let spare = try XCTUnwrap(slots.first)
        let result = try await harness.setCustomBehavior(
            id: spare.id,
            config: [intField("tapping_term_ms", 111)]
        )
        XCTAssertEqual(result, .setCustomBehaviorRespOk)

        let poolAfterSpareWrite = try await harness.getCustomBehaviors()
        XCTAssertEqual(
            poolAfterSpareWrite.behaviors.count,
            0,
            "the spare is still a spare: a write does not claim it"
        )
        let written = await harness.session.device.customBehaviours
        let storedValue = written.first { $0.id == spare.id }?.values["tapping_term_ms"]?.v
        XCTAssertEqual(storedValue, .intValue(111), "but the value landed in its RAM config")

        let onUnknownID = try await harness.setCustomBehavior(id: 4242, config: [])
        XCTAssertEqual(
            onUnknownID,
            .setCustomBehaviorRespNotFound,
            "an id that is no slot at all is NOT_FOUND"
        )
    }

    func testBehaviourEditsRaiseTheirOwnUnsavedFlag() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        try await assertBehavioursUnsaved(harness, false)
        let notifications = await harness.notifications()

        let holdTap = try await claim(harness, .holdTap, named: "Home-row A")
        try await assertBehavioursUnsaved(harness, true)
        let combosFlag = try await harness.combosHaveUnsavedChanges()
        XCTAssertFalse(combosFlag, "the behaviour pool's flag is its own")
        let keymapFlag = try await harness.hasUnsavedChanges()
        XCTAssertFalse(keymapFlag, "and not the keymap's either")

        let announced = await nextElement(
            from: notifications,
            awaited: "the behaviours unsaved-changes notification"
        )
        XCTAssertEqual(announced, .unsavedChangesChanged(.behaviors, hasUnsavedChanges: true))

        // Discard reloads NVS, where nothing has been saved, so the pool empties.
        try await harness.discardBehaviorChanges()
        try await assertBehavioursUnsaved(harness, false)
        let afterRefusal = try await harness.getCustomBehaviors()
        XCTAssertTrue(afterRefusal.behaviors.isEmpty)

        // A saved claim survives a discard.
        let kept = try await claim(harness, .holdTap, named: "Kept")
        _ = try await harness.saveBehaviorChanges()
        try await harness.discardBehaviorChanges()
        let afterSave = try await harness.getCustomBehaviors()
        XCTAssertEqual(afterSave.behaviors.map(\.id), [kept.id])
        XCTAssertEqual(afterSave.behaviors.first?.displayName, "Kept")
    }

    // MARK: - Stock Settings

    func testResetSettingsEmptiesBothForkPools() async throws {
        // `core.reset_settings` calls every subsystem's settings-reset hook, so
        // Stock Settings empties the combo pool and returns the behaviour pool to
        // twelve spares — for a keymap that declares neither.
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        _ = try await harness.addCombo(
            Zmk_Combos_Combo.with {
                $0.keyPositions = [0, 1]
                $0.binding = TemperBinding.kp(.a).proto
            }
        )
        _ = try await claim(harness, .holdTap, named: "Home-row A")

        _ = try await harness.client.request(.with { $0.core = .with { $0.resetSettings = true } })

        let combos = try await harness.getCombos()
        XCTAssertTrue(combos.combos.isEmpty)
        let pool = try await harness.getCustomBehaviors()
        XCTAssertTrue(pool.behaviors.isEmpty, "the behaviour pool is spares again")
        let combosFlag = try await harness.combosHaveUnsavedChanges()
        XCTAssertFalse(combosFlag)
        try await assertBehavioursUnsaved(harness, false)
        XCTAssertEqual(pool.max, 12, "reset frees the slots; it does not shrink the pool")
    }

    // MARK: - Awaiting assertions
    //
    // `XCTAssert*`'s value argument is an autoclosure, which cannot be
    // asynchronous, so a request and its expectation are two statements.

    private func assertSetCustomBehavior(
        _ harness: SyntheticDeviceHarness,
        id: UInt32,
        config: [Zmk_Behaviors_ConfigField],
        is expected: Zmk_Behaviors_SetCustomBehaviorResponse,
        _ message: String = "",
        line: UInt = #line
    ) async throws {
        let result = try await harness.setCustomBehavior(id: id, config: config)
        XCTAssertEqual(result, expected, message, line: line)
    }

    private func assertBehavioursUnsaved(
        _ harness: SyntheticDeviceHarness,
        _ expected: Bool,
        line: UInt = #line
    ) async throws {
        let flag = try await harness.behaviorsHaveUnsavedChanges()
        XCTAssertEqual(flag, expected, line: line)
    }

    // MARK: - Builders and readers

    @discardableResult
    private func claim(
        _ harness: SyntheticDeviceHarness,
        _ kind: TemperCustomBehaviourKind,
        named name: String,
        config: [Zmk_Behaviors_ConfigField] = []
    ) async throws -> Zmk_Behaviors_CustomBehavior {
        let reply = try await harness.addCustomBehavior(
            kind: kind.rawValue,
            displayName: name,
            config: config
        )
        guard case .ok(let details) = reply.result else {
            throw StudioError.unexpectedResponse
        }
        return details.behavior
    }

    private func readBack(
        _ harness: SyntheticDeviceHarness,
        id: UInt32
    ) async throws -> Zmk_Behaviors_CustomBehavior {
        let pool = try await harness.getCustomBehaviors()
        guard let behaviour = pool.behaviors.first(where: { $0.id == id }) else {
            throw StudioError.unexpectedResponse
        }
        return behaviour
    }

    private func field(
        _ behaviour: Zmk_Behaviors_CustomBehavior,
        _ key: String
    ) -> Zmk_Behaviors_ConfigField? {
        behaviour.config.first { $0.key == key }
    }

    private func intField(_ key: String, _ value: Int32) -> Zmk_Behaviors_ConfigField {
        .with { $0.key = key; $0.value = .with { $0.intValue = value } }
    }

    private func boolField(_ key: String, _ value: Bool) -> Zmk_Behaviors_ConfigField {
        .with { $0.key = key; $0.value = .with { $0.boolValue = value } }
    }

    private func enumField(_ key: String, _ index: UInt32) -> Zmk_Behaviors_ConfigField {
        .with { $0.key = key; $0.value = .with { $0.enumValue = index } }
    }

    private func positionsField(_ key: String, _ positions: [UInt32]) -> Zmk_Behaviors_ConfigField {
        .with {
            $0.key = key
            $0.value = .with { $0.positions = .with { $0.positions = positions } }
        }
    }
}
