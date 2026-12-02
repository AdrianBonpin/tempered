import XCTest
import SwiftProtobuf
@testable import Tempered

/// Ticket 16's route end-to-end: create, edit and remove through the **real**
/// `StudioClient` against the Synthetic Device, plus the states a fast in-process
/// device never lingers in (a write in flight, a typed refusal, a locked
/// keyboard), which a held-open gateway makes observable.
///
/// The model is the route's whole decision surface, so these are the tests that
/// stand in for clicking: availability from the reported total, the form from the
/// reported schema, client-side refusal before the wire, and the device's own
/// refusals surfaced rather than swallowed.
@MainActor
final class BehavioursModelTests: XCTestCase {
    // MARK: - What the route shows for a fresh keyboard

    func testLoadingAFreshTemperShowsTheDeclaredAvailability() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)

        await model.load()

        XCTAssertTrue(model.hasLoaded)
        XCTAssertTrue(model.rows.isEmpty, "every slot boots unclaimed, so nothing is listed")
        XCTAssertEqual(model.poolSummary, "12 runtime-behaviour slots on this keyboard")
        XCTAssertEqual(
            model.availability.map(\.summary),
            ["8 of 8 hold-tap slots free", "4 of 4 sticky-key slots free"],
            "the per-kind split derived from the reported total"
        )
        XCTAssertEqual(model.creatableKinds, ["hold-tap", "sticky-key"])
        XCTAssertTrue(model.canCreate("hold-tap"))
        XCTAssertTrue(model.canCreate("sticky-key"))
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.write, .idle)
    }

    // MARK: - Criterion 1, end to end: creating a hold-tap

    func testCreatingAHoldTapClaimsASlotAndOpensAFormFromTheReportedSchema() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()

        await model.beginCreate("hold-tap")

        XCTAssertNil(model.notice)
        XCTAssertEqual(model.write, .idle)
        XCTAssertEqual(model.rows.count, 1)
        XCTAssertEqual(model.rows[0].name, "Hold-Tap 1", "a name derived from the kind, not a table")
        XCTAssertEqual(model.rows[0].kind, "hold-tap")

        let editor = try XCTUnwrap(model.editor)
        XCTAssertTrue(editor.isNew)
        XCTAssertEqual(editor.form.kind, "hold-tap")
        XCTAssertEqual(
            editor.form.fields.map(\.key),
            [
                "tapping_term_ms",
                "quick_tap_ms",
                "require_prior_idle_ms",
                "flavor",
                "hold_trigger_on_release",
                "retro_tap",
                "hold_trigger_key_positions",
            ],
            "the schema the keyboard answered add_custom_behavior with"
        )
        XCTAssertEqual(editor.form["require_prior_idle_ms"]?.control, .integer(min: -1, max: 5000))
        XCTAssertEqual(editor.form["flavor"]?.control.names?.count, 4)
        XCTAssertEqual(editor.form["retro_tap"]?.control, .toggle)
        XCTAssertTrue(model.canSave, "the seeded values are inside the schema")
        XCTAssertEqual(model.issues, [])

        // The claim really happened on the device, not just in the model.
        let slots = await harness.session.device.customBehaviours
        XCTAssertEqual(slots.filter(\.isClaimed).count, 1)
        XCTAssertEqual(model.availability[0].claimed, 1)
        XCTAssertEqual(model.availability[0].summary, "7 of 8 hold-tap slots free")
    }

    // MARK: - Criterion 2, end to end: creating a sticky-key

    func testCreatingAStickyKeyRendersItsSchemaFields() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()

        await model.beginCreate("sticky-key")

        let editor = try XCTUnwrap(model.editor)
        XCTAssertEqual(editor.form.kind, "sticky-key")
        XCTAssertEqual(
            editor.form.fields.map(\.key),
            ["release_after_ms", "quick_release", "lazy", "ignore_modifiers"]
        )
        XCTAssertEqual(editor.form["release_after_ms"]?.value, .integer(1000))
        XCTAssertEqual(editor.form["quick_release"]?.control, .toggle)
        XCTAssertEqual(editor.form["lazy"]?.control, .toggle)
        XCTAssertEqual(editor.form["ignore_modifiers"]?.control, .toggle)
        XCTAssertEqual(model.availability[1].summary, "3 of 4 sticky-key slots free")
    }

    // MARK: - Criterion 5: edit and remove round-trip against the device

    func testEditingAFieldRoundTripsThroughTheDevice() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()
        await model.beginCreate("hold-tap")
        let id = try XCTUnwrap(model.editor?.id)

        model.update("tapping_term_ms", to: .integer(260))
        model.update("require_prior_idle_ms", to: .integer(-1))
        model.update("retro_tap", to: .toggle(true))
        model.updateName("Home-row A")
        await model.save()

        XCTAssertNil(model.editor, "a successful save closes the form")
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.rows.first?.name, "Home-row A")

        // The device holds what was written — read through the real client.
        let pool = try await harness.client.getCustomBehaviors()
        let behaviour = try XCTUnwrap(pool.behaviors.first { $0.id == id })
        XCTAssertEqual(behaviour.config.first { $0.key == "tapping_term_ms" }?.value.v, .intValue(260))
        XCTAssertEqual(
            behaviour.config.first { $0.key == "require_prior_idle_ms" }?.value.v,
            .intValue(-1),
            "the −1 floor travels as −1, not as a clamped 0"
        )
        XCTAssertEqual(behaviour.config.first { $0.key == "retro_tap" }?.value.v, .boolValue(true))

        // And a fresh model reads the edited values back into a form.
        let reopened = makeModel(harness)
        await reopened.load()
        reopened.beginEdit(id)
        let editor = try XCTUnwrap(reopened.editor)
        XCTAssertFalse(editor.isNew)
        XCTAssertEqual(editor.form.displayName, "Home-row A")
        XCTAssertEqual(editor.form["tapping_term_ms"]?.value, .integer(260))
        XCTAssertEqual(editor.form["require_prior_idle_ms"]?.value, .integer(-1))
        XCTAssertEqual(editor.form["retro_tap"]?.value, .toggle(true))
    }

    func testRemovingABehaviourFreesItsSlot() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()
        await model.beginCreate("hold-tap")
        let id = try XCTUnwrap(model.editor?.id)
        await model.save()
        XCTAssertEqual(model.rows.count, 1)

        await model.remove(id)

        XCTAssertTrue(model.rows.isEmpty)
        XCTAssertNil(model.notice)
        XCTAssertEqual(model.availability[0].summary, "8 of 8 hold-tap slots free")

        let slots = await harness.session.device.customBehaviours
        XCTAssertTrue(slots.allSatisfy { !$0.isClaimed }, "the slot went back to being a spare")
        let pool = try await harness.client.getCustomBehaviors()
        XCTAssertTrue(pool.behaviors.isEmpty)
    }

    func testCancellingACreateFreesTheSlotItClaimed() async throws {
        // The claim exists only to obtain the schema, so abandoning the form must
        // not leave a behaviour nobody described behind.
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()
        await model.beginCreate("hold-tap")
        XCTAssertEqual(model.rows.count, 1)

        await model.cancelEditing()

        XCTAssertNil(model.editor)
        XCTAssertTrue(model.rows.isEmpty)
        XCTAssertEqual(model.availability[0].summary, "8 of 8 hold-tap slots free")
        let slots = await harness.session.device.customBehaviours
        XCTAssertTrue(slots.allSatisfy { !$0.isClaimed })
    }

    func testCancellingAnEditLeavesTheBehaviourAlone() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()
        await model.beginCreate("hold-tap")
        let id = try XCTUnwrap(model.editor?.id)
        await model.save()

        model.beginEdit(id)
        model.update("tapping_term_ms", to: .integer(400))
        await model.cancelEditing()

        XCTAssertNil(model.editor)
        XCTAssertEqual(model.rows.count, 1, "an edit cancelled is a slot kept")
        let pool = try await harness.client.getCustomBehaviors()
        XCTAssertEqual(
            pool.behaviors.first { $0.id == id }?.config.first { $0.key == "tapping_term_ms" }?.value.v,
            .intValue(200),
            "nothing was written"
        )
    }

    // MARK: - Criterion 3: NO_SPACE is never reachable from an enabled control

    func testTheCreateControlClosesWhenAKindIsExhausted() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()

        for index in 1...8 {
            await model.beginCreate("hold-tap")
            XCTAssertNotNil(model.editor, "hold-tap \(index) of 8 claims a slot")
            await model.save()
        }

        XCTAssertEqual(model.rows.count, 8)
        XCTAssertEqual(
            model.availability[0].summary,
            "0 of 8 hold-tap slots free",
            "the per-kind figure, not the total's"
        )
        XCTAssertEqual(
            model.createRefusal(for: "hold-tap"),
            "No hold-tap slots free — remove one to make room."
        )
        XCTAssertFalse(model.canCreate("hold-tap"))
        XCTAssertTrue(model.canCreate("sticky-key"), "four sticky-key spares are untouched")
        XCTAssertEqual(model.availability[1].summary, "4 of 4 sticky-key slots free")

        // And the route refuses locally rather than letting the device answer: a
        // NO_SPACE the user could have been spared is exactly what must not happen.
        await model.beginCreate("hold-tap")
        XCTAssertNil(model.editor, "no form opens for a create that cannot succeed")
        XCTAssertNil(model.notice, "and no refusal was needed, because no request was sent")
        let slots = await harness.session.device.customBehaviours
        XCTAssertEqual(slots.filter(\.isClaimed).count, 8)
    }

    func testAnExhaustedPoolStillLeavesTheOtherKindCreatable() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()

        for _ in 1...8 {
            await model.beginCreate("hold-tap")
            await model.save()
        }
        for _ in 1...4 {
            await model.beginCreate("sticky-key")
            await model.save()
        }

        XCTAssertEqual(model.rows.count, 12)
        XCTAssertEqual(model.availability.map(\.free), [0, 0])
        XCTAssertFalse(model.canCreate("hold-tap"))
        XCTAssertFalse(model.canCreate("sticky-key"))
    }

    // MARK: - Criterion 6 and the validation split: nothing invalid reaches the wire

    func testAnInvalidFieldIsNeverSentAndTheDeviceKeepsItsValue() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()
        await model.beginCreate("hold-tap")
        let id = try XCTUnwrap(model.editor?.id)
        let requestsBefore = await setCustomBehaviourRequests(harness)

        model.update("tapping_term_ms", to: .integer(99_999))

        XCTAssertFalse(model.canSave, "the client refuses a value the schema does not allow")
        XCTAssertEqual(model.issues.map(\.key), ["tapping_term_ms"])
        XCTAssertEqual(model.issues.first?.reason, .aboveMaximum(5000))

        await model.save()

        let requestsAfter = await setCustomBehaviourRequests(harness)
        XCTAssertEqual(requestsAfter, requestsBefore, "the refused form was never put on the wire")
        let pool = try await harness.client.getCustomBehaviors()
        XCTAssertEqual(
            pool.behaviors.first { $0.id == id }?
                .config.first { $0.key == "tapping_term_ms" }?.value.v,
            .intValue(200),
            "the device still holds the pool node's default"
        )
        XCTAssertNotNil(model.editor, "and the form stays open to be fixed")
        XCTAssertEqual(model.notice?.severity, .refusal)
    }

    func testTheThirtyTwoPositionCapIsRefusedBeforeTheWire() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()
        await model.beginCreate("hold-tap")
        let requestsBefore = await setCustomBehaviourRequests(harness)

        model.update("hold_trigger_key_positions", to: .keyPositions(Array(0..<33).map(UInt32.init)))

        XCTAssertFalse(model.canSave)
        XCTAssertEqual(
            model.issues.first?.reason,
            .tooManyPositions(limit: 32, given: 33)
        )
        XCTAssertEqual(
            model.issues.first?.message,
            "Hold trigger key positions accepts at most 32 key positions; 33 were given."
        )

        await model.save()
        let requestsAfter = await setCustomBehaviourRequests(harness)
        XCTAssertEqual(requestsAfter, requestsBefore, "33 positions never reached the wire")

        // Exactly the cap is accepted and written.
        model.update("hold_trigger_key_positions", to: .keyPositions(Array(0..<32).map(UInt32.init)))
        XCTAssertTrue(model.canSave)
        let id = try XCTUnwrap(model.editor?.id)
        await model.save()
        let pool = try await harness.client.getCustomBehaviors()
        XCTAssertEqual(
            pool.behaviors.first { $0.id == id }?
                .config.first { $0.key == "hold_trigger_key_positions" }?.value.v,
            .positions(.with { $0.positions = Array(0..<32).map(UInt32.init) })
        )
    }

    // MARK: - The device's own refusals are surfaced, never swallowed

    func testTheDevicesNotFoundSurfacesAsATypedNotice() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()
        await model.beginCreate("hold-tap")
        let id = try XCTUnwrap(model.editor?.id)
        await model.save()
        await model.remove(id)
        XCTAssertNil(model.notice)

        // Removing it again: no *claimed* slot has that id.
        await model.remove(id)

        XCTAssertEqual(model.notice?.code, "REMOVE_CUSTOM_BEHAVIOR_ERR_NOT_FOUND")
        XCTAssertEqual(model.notice?.severity, .refusal)
        XCTAssertTrue(
            model.notice?.message.contains("not on the keyboard any more") == true,
            "the refusal says what happened: got \(model.notice?.message ?? "nothing")"
        )
    }

    func testALockedKeyboardRefusalIsSurfacedAndNothingIsClaimed() async throws {
        let harness = SyntheticDeviceHarness(persona: .lockedTemper)
        _ = try await harness.client.getDeviceInfo()
        _ = try await harness.client.getLockState()
        _ = try await harness.client.probeCapabilities()
        let model = makeModel(harness)

        // Reads are answered on a locked keyboard, so the route loads…
        await model.load()
        XCTAssertTrue(model.hasLoaded)
        XCTAssertTrue(model.canCreate("hold-tap"), "availability is a read, not a write")

        // …and the write is refused by the client's lock gate, which the route
        // reports rather than hiding.
        await model.beginCreate("hold-tap")

        XCTAssertNil(model.editor)
        XCTAssertEqual(model.notice?.code, "UNLOCK_REQUIRED")
        XCTAssertTrue(
            model.notice?.message.contains("locked") == true,
            "got \(model.notice?.message ?? "nothing")"
        )
        let slots = await harness.session.device.customBehaviours
        XCTAssertTrue(slots.allSatisfy { !$0.isClaimed })
    }

    // MARK: - Criterion 4: sub-bindings are displayed from the device

    func testSubBindingsAreReadFromTheDevicesBehaviourDetails() async throws {
        let harness = try await connectedHarness()
        let model = makeModel(harness)
        await model.load()
        await model.beginCreate("hold-tap")
        let id = try XCTUnwrap(model.editor?.id)

        XCTAssertEqual(model.editor?.subBindings.cellCount, 2)
        XCTAssertEqual(model.rows.first?.subBindings.cellCount, 2)
        XCTAssertTrue(
            model.rows.first?.subBindings.summary.contains("2 binding cells") == true,
            "the row shows the read-only summary: got \(model.rows.first?.subBindings.summary ?? "nothing")"
        )

        await model.save()
        await model.beginCreate("sticky-key")
        XCTAssertEqual(model.editor?.subBindings.cellCount, 1, "a sticky key takes one cell")
        await model.cancelEditing()

        // A hold-tap and a sticky key are the two shapes the fork serves.
        XCTAssertNotNil(id)
    }

    // MARK: - In-flight writes are visibly in flight

    func testAWriteInFlightIsVisibleAndBlocksASecondOne() async throws {
        let stub = StubBehaviourGateway()
        let model = BehavioursModel(gateway: stub)
        await model.load()
        await stub.holdWrites()

        let create = Task { await model.beginCreate("hold-tap") }

        await waitUntil("the create to be in flight") { model.write != .idle }
        XCTAssertEqual(model.write, .creating(label: "Creating a hold-tap…"))
        XCTAssertEqual(model.write.label, "Creating a hold-tap…")
        XCTAssertEqual(model.write.isInFlight, true)
        XCTAssertFalse(model.canCreate("hold-tap"), "a second create cannot start underneath it")
        XCTAssertFalse(model.canSave)

        await stub.release()
        await create.value

        XCTAssertEqual(model.write, .idle)
        XCTAssertEqual(model.rows.count, 1)
        let log = await stub.log
        XCTAssertEqual(
            log,
            [
                "get_custom_behaviors",
                "add(hold-tap)",
                "get_custom_behaviors",
                "get_behavior_details(15)",
            ],
            "one claim, then a re-read of the pool and the new behaviour's details"
        )
    }

    func testASaveInFlightIsVisibleToo() async throws {
        let stub = StubBehaviourGateway()
        let model = BehavioursModel(gateway: stub)
        await model.load()
        await model.beginCreate("hold-tap")
        model.update("tapping_term_ms", to: .integer(240))
        await stub.holdWrites()

        let save = Task { await model.save() }

        await waitUntil("the save to be in flight") { model.write != .idle }
        XCTAssertEqual(model.write.label, "Saving…")
        XCTAssertNotNil(model.editor, "the form stays open until the keyboard answers")
        XCTAssertFalse(model.canSave, "a second save cannot start underneath it")

        await stub.release()
        await save.value

        XCTAssertEqual(model.write, .idle)
        XCTAssertNil(model.editor)
        let written = await stub.value(of: "tapping_term_ms", in: 15)
        XCTAssertEqual(written?.v, .intValue(240))
    }

    func testAPoolReadIsNeverAnEmptyState() async throws {
        let stub = StubBehaviourGateway()
        let model = BehavioursModel(gateway: stub)

        XCTAssertFalse(model.hasLoaded, "nothing is claimed before the first read answers")
        XCTAssertTrue(model.isLoading == false)

        await model.load()
        XCTAssertTrue(model.hasLoaded)
        XCTAssertFalse(model.isLoading)
    }

    func testAnUnreconciledPoolIsNotGuessedAt() async throws {
        // A keyboard reporting a total the client's partition does not add up to:
        // per-kind availability is unknown, so the panel says so instead of
        // inventing a number.
        let stub = StubBehaviourGateway()
        await stub.setTotalCapacity(13)
        let model = BehavioursModel(gateway: stub)
        await model.load()

        XCTAssertEqual(model.availability.map(\.free), [nil, nil])
        XCTAssertEqual(
            model.availability[0].summary,
            "0 hold-tap slots claimed; this keyboard does not report how many it has."
        )
        XCTAssertEqual(model.createRefusal(for: "hold-tap"), nil, "no number to refuse with")
        XCTAssertTrue(model.canCreate("hold-tap"), "the pool as a whole has room, so the device decides")
    }

    // MARK: - Copy for the failures a session can hit

    func testTypedErrorsBecomeSentencesWithTheProtocolsCode() {
        XCTAssertEqual(
            BehavioursModel.notice(for: StudioError.unlockRequired).code,
            "UNLOCK_REQUIRED"
        )
        XCTAssertEqual(
            BehavioursModel.notice(for: StudioError.rpcNotFound).message,
            "This keyboard does not implement runtime behaviours."
        )
        XCTAssertEqual(
            BehavioursModel.notice(for: StudioError.timedOut(after: .seconds(4))).severity,
            .refusal
        )
        XCTAssertNil(
            StudioError.timedOut(after: .seconds(4)).protocolCode,
            "a timeout is not an RPC error condition, so it carries no protocol code"
        )
        XCTAssertEqual(StudioError.generic.protocolCode, "GENERIC")
    }

    // MARK: - Fixtures

    private func connectedHarness(
        persona: SyntheticDevicePersona = .temper
    ) async throws -> SyntheticDeviceHarness {
        // The handshake a real session runs, through the client rather than the
        // harness's convenience: everything here is reached through Sendable
        // handles (`StudioClient`, `SyntheticDevice`), so the test's `@MainActor`
        // isolation never has to hand the harness itself to another actor.
        let harness = SyntheticDeviceHarness(persona: persona)
        _ = try await harness.client.getDeviceInfo()
        _ = try await harness.client.getLockState()
        _ = try await harness.client.probeCapabilities()
        return harness
    }

    private func makeModel(_ harness: SyntheticDeviceHarness) -> BehavioursModel {
        BehavioursModel(gateway: StudioBehaviourGateway(client: harness.client))
    }

    /// How many `set_custom_behavior` requests the device has received, so a test
    /// can prove a refused form never became a frame.
    private func setCustomBehaviourRequests(_ harness: SyntheticDeviceHarness) async -> Int {
        let log = await harness.session.device.requestLog
        return log.filter { request in
            guard case .behaviors(let behaviors) = request.subsystem else { return false }
            switch behaviors.requestType {
            case .setCustomBehavior?: return true
            default: return false
            }
        }.count
    }

    /// Spins until `condition` holds, yielding so a `@MainActor` task can run.
    ///
    /// A yield loop rather than a sleep: the work being waited for is a task on
    /// this actor, and every yield gives it the turn it needs.
    private func waitUntil(
        _ description: String,
        spins: Int = 10_000,
        _ condition: () -> Bool
    ) async {
        for _ in 0..<spins {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("timed out waiting for \(description)")
    }
}

extension BehaviourFieldControl {
    /// The options of a choice control, for assertions.
    var names: [String]? {
        if case .choice(let names) = self { return names }
        return nil
    }
}
