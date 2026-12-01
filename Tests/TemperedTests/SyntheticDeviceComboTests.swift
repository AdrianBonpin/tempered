import XCTest
@testable import Tempered

/// Proves the Synthetic Device serves the Temper's `combos` subsystem the way the
/// fork firmware does: sparse pool slots with the capacity the firmware reports,
/// `set` creating an empty slot, and — the point of the fixture — the firmware's
/// **validation gaps** reproduced rather than tidied up.
///
/// Every expectation here is transcribed from
/// `app/src/studio/combo_subsystem.c` and `app/src/combo.c` at the pin
/// `temper-case-and-config/config/west.yml` names, which is why the gap tests are
/// written as tests at all: they are the guard that stops a later change from
/// "helpfully" adding a range check the keyboard does not have, which would make
/// the client's own validation look unnecessary and then fail on hardware.
///
/// Ticket 15 builds its route on exactly these replies.
final class SyntheticDeviceComboTests: XCTestCase {
    // MARK: - Capacity and sparse slots

    func testAFreshTemperReportsItsComboPoolEmptyWithTheCapacityTheFirmwareReports() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let probe = await harness.client.probedCapabilities()
        XCTAssertEqual(probe?.combos, .supported, "the fork answers the probe")

        let pool = try await harness.getCombos()
        XCTAssertTrue(
            pool.combos.isEmpty,
            "the Temper's keymap declares no combos, so a freshly booted pool is empty"
        )
        XCTAssertEqual(
            pool.maxCombos,
            64,
            "CONFIG_ZMK_COMBO_MAX_COMBOS's default: the number of pool slots"
        )
        XCTAssertEqual(
            pool.maxKeysPerCombo,
            4,
            "CONFIG_ZMK_COMBO_MAX_KEYS_PER_COMBO_RUNTIME's default, no devicetree combo widening it"
        )
    }

    func testSparseIndicesStaySparse() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        // Two edits that leave holes on purpose: slot 3, then the lowest free slot
        // (0), then a distant one.
        let setAtThree = try await harness.setCombo(index: 3, combo: combo(.a))
        XCTAssertEqual(setAtThree, .setComboRespOk)
        let added = try await harness.addCombo(combo(.b))
        guard case .ok(let created) = added.result else {
            return XCTFail("an empty pool has room")
        }
        XCTAssertEqual(created.index, 0, "add claims the LOWEST free slot, not the next one up")
        let setAtTen = try await harness.setCombo(index: 10, combo: combo(.c))
        XCTAssertEqual(setAtTen, .setComboRespOk)

        let pool = try await harness.getCombos()
        XCTAssertEqual(
            pool.combos.map(\.index),
            [0, 3, 10],
            "an absent index is an empty slot: it is not reported as present-and-empty, and the "
                + "reported order follows the pool, not the order the edits arrived in"
        )
        XCTAssertEqual(pool.combos.count, 3, "no filler entries for the gaps")
        XCTAssertEqual(pool.combos[1].combo.binding.param1, Keycode.a.rawValue)
        XCTAssertEqual(pool.combos[1].combo.keyPositions, [0, 1])
    }

    func testSettingAnEmptySlotCreatesItThere() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        // Slot 40 has never held anything, and it is not adjacent to any other.
        let setAtForty = try await harness.setCombo(index: 40, combo: combo(.escape))
        XCTAssertEqual(setAtForty, .setComboRespOk)

        let pool = try await harness.getCombos()
        XCTAssertEqual(pool.combos.map(\.index), [40])
        XCTAssertEqual(pool.combos.first?.combo.timeoutMs, 200)

        let held = await harness.session.device.combos
        XCTAssertNotNil(held[40], "the write created the combo in the slot it named")
        XCTAssertNil(held[0], "and created nothing anywhere else")
    }

    func testThePoolHonoursItsCapacityAndAnswersNoSpaceBeyondIt() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        for index in 0..<Int(TemperForkPool.comboCapacity) {
            let added = try await harness.addCombo(combo(.a))
            guard case .ok(let created) = added.result else {
                return XCTFail("slot \(index) of \(TemperForkPool.comboCapacity) must be claimable")
            }
            XCTAssertEqual(created.index, UInt32(index), "add fills the pool from the bottom")
        }

        let overflow = try await harness.addCombo(combo(.a))
        guard case .err(let code) = overflow.result else {
            return XCTFail("a full pool has nowhere to put a combo")
        }
        XCTAssertEqual(code, .addComboErrNoSpace, "the code a client must be able to trust")

        // And a `set` past the last slot is a location problem, not a space one:
        // the firmware's `zmk_combos_set` rejects any index >= the pool size.
        try await assertSetCombo(
            harness,
            index: TemperForkPool.comboCapacity,
            combo(.a),
            is: .setComboRespInvalidLocation
        )
    }

    // MARK: - The firmware's validation gaps, pinned

    func testAnOutOfRangeTimeoutPriorIdleAndLayerMaskAreStoredAsSent() async throws {
        // The gap this fixture exists to reproduce: the firmware does not
        // range-check `timeout_ms`, `require_prior_idle_ms` or `layers`.
        // `combo_from_proto` copies all three straight into the slot and
        // `zmk_combos_set` never inspects them, so nonsense is stored rather than
        // refused — which is exactly why the client owns this validation
        // (tickets 15 and 20).
        //
        // If this test ever fails, someone added a server-side range check the
        // keyboard does not have.
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let wild = Zmk_Combos_Combo.with {
            $0.keyPositions = [0, 1]
            $0.binding = binding(.escape)
            $0.timeoutMs = 60_000          // no ceiling the firmware cares about
            $0.requirePriorIdleMs = -500   // below the client's −1 floor
            $0.layers = 0xFFFF_FFFF        // layers this keymap does not have
            $0.slowRelease = true
        }

        try await assertSetCombo(
            harness,
            index: 5,
            wild,
            is: .setComboRespOk,
            "the device must not second-guess fields the firmware stores verbatim"
        )

        let stored = try await harness.getCombos().combos.first { $0.index == 5 }?.combo
        XCTAssertEqual(stored?.timeoutMs, 60_000, "stored as sent")
        XCTAssertEqual(stored?.requirePriorIdleMs, -500, "stored as sent, floor and all")
        XCTAssertEqual(stored?.layers, 0xFFFF_FFFF, "0 means all layers; a nonsense mask means nonsense")
        XCTAssertEqual(stored?.slowRelease, true)
    }

    func testDuplicateKeyPositionsAreAccepted() async throws {
        // Another gap, and a real one to reproduce rather than fix: each position
        // is bounded, the *set* never is, so a combo may name the same key twice.
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let doubled = Zmk_Combos_Combo.with {
            $0.keyPositions = [7, 7]
            $0.binding = binding(.a)
        }
        let setDoubled = try await harness.setCombo(index: 0, combo: doubled)
        XCTAssertEqual(setDoubled, .setComboRespOk)
        let stored = try await harness.getCombos().combos.first?.combo
        XCTAssertEqual(stored?.keyPositions, [7, 7])
    }

    // MARK: - What the firmware does resolve

    func testTheBoundsTheFirmwareDoesCheckAreEnforced() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        // ZMK_COMBO_MAX_KEYS is the DTO array's capacity.
        let tooMany = Zmk_Combos_Combo.with {
            $0.keyPositions = (0..<Int32(TemperForkPool.comboKeyPositionLimit) + 1).map { $0 }
            $0.binding = binding(.a)
        }
        try await assertSetCombo(
            harness,
            index: 0,
            tooMany,
            is: .setComboRespInvalidLocation,
            "more positions than the wire array can carry"
        )

        // The per-combo key count the device reports as max_keys_per_combo.
        let fiveKeys = Zmk_Combos_Combo.with {
            $0.keyPositions = [0, 1, 2, 3, 4]
            $0.binding = binding(.a)
        }
        try await assertSetCombo(
            harness,
            index: 0,
            fiveKeys,
            is: .setComboRespInvalidLocation,
            "one key beyond the reported max_keys_per_combo"
        )

        let empty = Zmk_Combos_Combo.with {
            $0.keyPositions = []
            $0.binding = binding(.a)
        }
        try await assertSetCombo(
            harness,
            index: 0,
            empty,
            is: .setComboRespInvalidLocation,
            "a combo with no keys is not a combo"
        )

        let offTheKeymap = Zmk_Combos_Combo.with {
            $0.keyPositions = [Int32(TemperProfile.keyPositionCount)]
            $0.binding = binding(.a)
        }
        try await assertSetCombo(
            harness,
            index: 0,
            offTheKeymap,
            is: .setComboRespInvalidLocation,
            "a key position the Physical Layout does not have"
        )

        // A binding naming a behaviour the keyboard does not know, and no binding
        // at all: both are the firmware's INVALID_BEHAVIOR.
        let unknownBehaviour = Zmk_Combos_Combo.with {
            $0.keyPositions = [0, 1]
            $0.binding = .with {
                $0.behaviorID = 999
                $0.param1 = Keycode.a.rawValue
            }
        }
        try await assertSetCombo(
            harness,
            index: 0,
            unknownBehaviour,
            is: .setComboRespInvalidBehavior
        )

        let noBinding = Zmk_Combos_Combo.with { $0.keyPositions = [0, 1] }
        try await assertSetCombo(
            harness,
            index: 0,
            noBinding,
            is: .setComboRespInvalidBehavior
        )

        let pool = try await harness.getCombos()
        XCTAssertTrue(pool.combos.isEmpty, "a refused edit writes nothing")
    }

    func testAddFlattensEveryInvalidComboIntoInvalidParameters() async throws {
        // `add_combo` maps `combo_from_proto`'s three codes onto its own single
        // "bad request" code, so an add cannot tell a 5-key combo from an unknown
        // behaviour. Reproduced because a client that expects INVALID_LOCATION
        // here would show the wrong explanation.
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let fiveKeys = Zmk_Combos_Combo.with {
            $0.keyPositions = [0, 1, 2, 3, 4]
            $0.binding = binding(.a)
        }

        let refused = try await harness.addCombo(fiveKeys)
        guard case .err(let code) = refused.result else {
            return XCTFail("the device cannot place a combo it will not accept")
        }
        XCTAssertEqual(code, .addComboErrInvalidParameters)

        let pool = try await harness.getCombos()
        XCTAssertTrue(pool.combos.isEmpty)
    }

    // MARK: - Round-trip

    func testAComboRoundTripsOverTheWire() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        let added = try await harness.addCombo(
            Zmk_Combos_Combo.with {
                $0.keyPositions = [12, 13]
                $0.binding = binding(.escape)
                $0.timeoutMs = 250
                $0.requirePriorIdleMs = -1
                $0.layers = 0b10
                $0.slowRelease = false
            }
        )
        guard case .ok(let created) = added.result else {
            return XCTFail("the pool is empty")
        }
        XCTAssertEqual(created.index, 0)
        XCTAssertEqual(created.combo.keyPositions, [12, 13], "the reply echoes the combo as sent")

        // Edit it in place: a different chord, a different binding, a different
        // timeout.
        let edited = Zmk_Combos_Combo.with {
            $0.keyPositions = [20, 21, 22]
            $0.binding = binding(.delete)
            $0.timeoutMs = 275
            $0.requirePriorIdleMs = 30
            $0.layers = 0b11
            $0.slowRelease = true
        }
        let setEdited = try await harness.setCombo(index: created.index, combo: edited)
        XCTAssertEqual(setEdited, .setComboRespOk)

        let stored = try await harness.getCombos().combos.first { $0.index == created.index }?.combo
        XCTAssertEqual(stored, edited, "the edit survives a fresh read over the wire")

        let removed = try await harness.removeCombo(at: created.index)
        guard case .ok = removed.result else {
            return XCTFail("an occupied slot can be removed")
        }
        let afterRemoval = try await harness.getCombos()
        XCTAssertTrue(afterRemoval.combos.isEmpty)
        XCTAssertEqual(
            afterRemoval.maxCombos,
            TemperForkPool.comboCapacity,
            "removing a combo frees a slot, it does not shrink the pool"
        )
    }

    // MARK: - Unsaved changes

    func testComboEditsRaiseTheCombosFlagAndSaveOrDiscardClearsIt() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()

        try await assertCombosUnsaved(harness, false)
        let notifications = await harness.notifications()

        let setAtZero = try await harness.setCombo(index: 0, combo: combo(.a))
        XCTAssertEqual(setAtZero, .setComboRespOk)
        try await assertCombosUnsaved(harness, true)
        let keymapFlag = try await harness.hasUnsavedChanges()
        XCTAssertFalse(
            keymapFlag,
            "the combos pool's flag is its own: it must not be reported as a keymap change"
        )

        let announced = await nextElement(
            from: notifications,
            awaited: "the combos unsaved-changes notification"
        )
        XCTAssertEqual(announced, .unsavedChangesChanged(.combos, hasUnsavedChanges: true))

        // Discard puts the pool back to NVS, which holds nothing yet.
        try await harness.discardComboChanges()
        try await assertCombosUnsaved(harness, false)
        let afterDiscard = try await harness.getCombos()
        XCTAssertTrue(afterDiscard.combos.isEmpty, "discard reloaded NVS")

        // An edit that is then saved survives a discard.
        let setAtTwo = try await harness.setCombo(index: 2, combo: combo(.b))
        XCTAssertEqual(setAtTwo, .setComboRespOk)
        let saved = try await harness.saveComboChanges()
        XCTAssertEqual(saved.result, .ok(true))
        try await assertCombosUnsaved(harness, false)
        try await harness.discardComboChanges()
        let afterSave = try await harness.getCombos()
        XCTAssertEqual(afterSave.combos.map(\.index), [2], "NVS kept the saved combo")
    }

    // MARK: - Awaiting assertions
    //
    // `XCTAssertEqual`'s value argument is an autoclosure, which cannot be
    // asynchronous, so a request and its expectation are two statements.

    private func assertSetCombo(
        _ harness: SyntheticDeviceHarness,
        index: UInt32,
        _ combo: Zmk_Combos_Combo,
        is expected: Zmk_Combos_SetComboResponse,
        _ message: String = "",
        line: UInt = #line
    ) async throws {
        let result = try await harness.setCombo(index: index, combo: combo)
        XCTAssertEqual(result, expected, message, line: line)
    }

    private func assertCombosUnsaved(
        _ harness: SyntheticDeviceHarness,
        _ expected: Bool,
        line: UInt = #line
    ) async throws {
        let flag = try await harness.combosHaveUnsavedChanges()
        XCTAssertEqual(flag, expected, line: line)
    }

    // MARK: - Builders

    private func binding(_ usage: Keycode) -> Zmk_Keymap_BehaviorBinding {
        TemperBinding.kp(usage).proto
    }

    /// A valid two-key combo whose binding presses `usage`.
    private func combo(_ usage: Keycode) -> Zmk_Combos_Combo {
        .with {
            $0.keyPositions = [0, 1]
            $0.binding = binding(usage)
            $0.timeoutMs = 200
        }
    }
}
