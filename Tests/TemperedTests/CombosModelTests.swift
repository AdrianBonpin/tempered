import XCTest
@testable import Tempered

/// The Combos route's model against the Synthetic Temper: sparse listing, the
/// add/edit/remove round-trips, and — the ticket's core — that an invalid combo
/// costs **no frame at all**.
///
/// The device is the real one (`SyntheticDeviceSession`), the client is the real one
/// (`StudioClient`), and the counts are taken on a `CountingTransport` under the
/// client, so "nothing was written" is a fact about the wire rather than a fact
/// about an error value. Everything above the transport is the code the app ships.
@MainActor
final class CombosModelTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixture

    private struct Fixture {
        let device: SyntheticDeviceSession
        let counting: CountingTransport
        let client: StudioClient
    }

    /// A Synthetic Device with a live client on the other end of a counted pipe, and
    /// the handshake a session runs before it edits (device info, lock state, the
    /// Capability Probe).
    private func makeFixture(persona: SyntheticDevicePersona = .temper) async throws -> Fixture {
        let device = SyntheticDeviceSession(persona: persona)
        let counting = CountingTransport(wrapping: device.clientTransport)
        let client = StudioClient(transport: counting)
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()
        return Fixture(device: device, counting: counting, client: client)
    }

    /// A loaded model, and the client it read through.
    private func loadedModel(_ fixture: Fixture) async throws -> CombosModel {
        let model = CombosModel()
        await model.load(using: fixture.client, behaviours: try await fixture.client.sessionBehaviourCatalog())
        return model
    }

    /// Completes a draft into a well-formed combo in slots 0 and 1, firing Escape.
    private func completeDraft(_ model: CombosModel) {
        model.beginAdd()
        model.togglePosition(0)
        model.togglePosition(1)
        model.choose(behaviourID: TemperBehaviour.keyPress.localID)
        model.setParameter(at: 0, to: Keycode.escape.rawValue)
    }

    // MARK: - Criterion 1: sparse-index truth

    func testAFreshTemperListsNoCombosAndSaysSoWithItsCapacity() async throws {
        let fixture = try await makeFixture()
        let model = try await loadedModel(fixture)

        XCTAssertEqual(model.state, .ready)
        XCTAssertTrue(model.isEmpty, "the empty state is the keyboard's own answer, not an assumption")
        XCTAssertEqual(model.pool.capacity, TemperForkPool.comboCapacity)
        XCTAssertEqual(model.poolSummary, "0 of 64 combo slots in use")
        XCTAssertEqual(model.poolIndices, "none")
        XCTAssertTrue(model.rows.isEmpty)
        XCTAssertTrue(model.canAdd, "an empty pool offers the first combo")
        XCTAssertNil(model.addRefusal)
    }

    func testAGapBetweenSlotsIsNotListedAsARow() async throws {
        let fixture = try await makeFixture()
        // Two combos the pool did not place adjacently: slot 3 by a `set` (which
        // creates the slot it names) and slot 10 by another.
        _ = try await fixture.client.setCombo(index: 3, combo: comboValue(.a).proto)
        _ = try await fixture.client.setCombo(index: 10, combo: comboValue(.b).proto)

        let model = try await loadedModel(fixture)

        XCTAssertEqual(model.rows.map(\.index), [3, 10], "two rows, for the two occupied slots")
        XCTAssertEqual(model.poolIndices, "3, 10")
        XCTAssertEqual(model.poolSummary, "2 of 64 combo slots in use")
        XCTAssertFalse(model.isEmpty)
        XCTAssertEqual(model.rows[0].chord, "keys 0, 1")
        XCTAssertEqual(
            model.rows[0].binding,
            "A",
            "the plain-English sentence comes from the keyboard's own behaviour metadata"
        )
        XCTAssertEqual(model.rows[0].settings, "50 ms window · every layer · prior idle 0 ms · slow release off")
    }

    func testTheLowestFreeSlotIsWhereAnAddWillLand() async throws {
        let fixture = try await makeFixture()
        _ = try await fixture.client.setCombo(index: 0, combo: comboValue(.a).proto)
        _ = try await fixture.client.setCombo(index: 2, combo: comboValue(.b).proto)

        let model = try await loadedModel(fixture)
        XCTAssertEqual(model.pool.firstFreeIndex, 1, "slot 1 is the gap the add fills")

        completeDraft(model)
        await model.save(using: fixture.client)

        XCTAssertEqual(model.rows.map(\.index), [0, 1, 2], "the new combo took the lowest free slot")
    }

    // MARK: - Criterion 2: the empty state

    func testTheEmptyStateExplainsEmptinessAndOffersTheFirstCombo() async throws {
        let fixture = try await makeFixture()
        let model = try await loadedModel(fixture)

        XCTAssertTrue(model.isEmpty)
        XCTAssertTrue(
            model.canAdd,
            "the empty card's button is enabled, which is what makes it an offer rather than a notice"
        )

        model.beginAdd()
        XCTAssertEqual(model.draftTitle, "New combo")
        XCTAssertEqual(model.draftPositions, "none yet")
        XCTAssertEqual(model.draftBinding, "no binding chosen yet")
        XCTAssertFalse(model.canSave, "an empty draft is not writable")
    }

    // MARK: - Criterion 3: positions and a binding pick a combo

    func testAddingAComboPicksPositionsAndABindingAndItAppears() async throws {
        let fixture = try await makeFixture()
        let model = try await loadedModel(fixture)

        completeDraft(model)
        model.setTimeoutMs(120)
        XCTAssertEqual(model.draftPositions, "0, 1")
        XCTAssertEqual(model.draftBinding, "Escape")
        XCTAssertTrue(model.canSave, "a complete, valid draft may be written")

        await model.save(using: fixture.client)

        XCTAssertNil(model.draft, "an accepted write closes the form")
        XCTAssertEqual(model.notice?.severity, .information)
        XCTAssertEqual(model.notice?.message, "The combo was created in slot 0.")
        XCTAssertEqual(model.rows.map(\.index), [0])

        // …and the keyboard holds it: the round trip is the device's, not the model's.
        let stored = try await fixture.client.getCombos().combos.first { $0.index == 0 }?.combo
        XCTAssertEqual(stored?.keyPositions, [0, 1])
        XCTAssertEqual(stored?.binding.param1, Keycode.escape.rawValue)
        XCTAssertEqual(stored?.timeoutMs, 120)
        XCTAssertEqual(stored?.layers, 0, "every layer, which is what the draft started with")
    }

    func testAddingWithALayerMaskAndSlowReleaseWritesBoth() async throws {
        let fixture = try await makeFixture()
        let model = try await loadedModel(fixture)

        completeDraft(model)
        model.toggleLayer(1)
        model.setSlowRelease(true)
        XCTAssertEqual(model.draftLayers, "CTL", "the keyboard's own name for layer 1")

        await model.save(using: fixture.client)

        let stored = try await fixture.client.getCombos().combos.first?.combo
        XCTAssertEqual(stored?.layers, 0b10)
        XCTAssertEqual(stored?.slowRelease, true)
        XCTAssertEqual(model.rows.first?.settings, "50 ms window · CTL · prior idle 0 ms · slow release on")
    }

    // MARK: - Criterion 6: invalid never reaches the wire

    func testNoFrameIsWrittenForAnyInvalidCombo() async throws {
        let fixture = try await makeFixture()
        let model = try await loadedModel(fixture)

        // Each case is one way a combo can be wrong that the firmware would store
        // anyway — or, for the missing binding, refuse without saying why.
        let cases: [(name: String, field: ComboIssue.Field, arrange: (CombosModel) -> Void)] = [
            ("a chord window beyond the rail", .timeoutMs, { $0.setTimeoutMs(60_000) }),
            ("a prior idle below its −1 floor", .requirePriorIdleMs, { $0.setRequirePriorIdleMs(-500) }),
            ("a layer mask naming a Reserved Layer", .layers, { $0.toggleLayer(TemperProfile.reservedLayerIDs[0]) }),
        ]

        for invalid in cases {
            model.beginAdd()
            model.togglePosition(0)
            model.togglePosition(1)
            model.choose(behaviourID: TemperBehaviour.keyPress.localID)
            invalid.arrange(model)

            XCTAssertFalse(model.canSave, "\(invalid.name) must close Save")
            XCTAssertTrue(
                model.issues.contains { $0.field == invalid.field },
                "\(invalid.name) is reported against its own field"
            )

            fixture.counting.reset()
            await model.save(using: fixture.client)

            XCTAssertEqual(
                fixture.counting.writeCount, 0,
                "\(invalid.name) must not cost a single frame"
            )
            XCTAssertEqual(model.notice?.severity, .refusal)
            XCTAssertTrue(
                model.notice?.message.hasPrefix("Nothing was written") == true,
                "the refusal says plainly that nothing was written: \(model.notice?.message ?? "")"
            )
            XCTAssertNotNil(model.draft, "a refused write keeps the form open")
            model.cancelDraft()
        }

        // A combo with no binding at all: the wire's `has_binding` check would answer
        // INVALID_BEHAVIOR, and the client refuses it before asking.
        model.beginAdd()
        model.togglePosition(0)
        XCTAssertTrue(model.issues.contains { $0.field == .binding })
        fixture.counting.reset()
        await model.save(using: fixture.client)
        XCTAssertEqual(fixture.counting.writeCount, 0, "a combo with no binding is never written")
        model.cancelDraft()

        // Nothing reached the keyboard through any of it.
        let pool = try await fixture.client.getCombos()
        XCTAssertTrue(pool.combos.isEmpty, "the pool is still empty after six refused writes")
        XCTAssertEqual(model.rows.count, 0)
    }

    /// A full pool is not offered a create at all — the client's own arithmetic
    /// answers before the keyboard would answer `NO_SPACE`.
    func testAFullPoolNeverOffersACreate() async throws {
        let fixture = try await makeFixture()
        let model = try await loadedModel(fixture)

        // Fill the pool past the point where an add can land, so the client's own
        // arithmetic (not its validation) is what collides with the keyboard.
        for index in 0..<Int(TemperForkPool.comboCapacity) {
            _ = try await fixture.client.setCombo(index: UInt32(index), combo: comboValue(.a).proto)
        }
        await model.load(using: fixture.client, behaviours: try await fixture.client.sessionBehaviourCatalog())
        XCTAssertTrue(model.pool.isFull)
        XCTAssertFalse(model.canAdd, "a full pool never offers a create")
        XCTAssertEqual(model.addRefusal, "All 64 combo slots are taken — remove one to make room.")
    }

    // MARK: - Criterion 5: editing persists

    func testEditingAnOccupiedSlotPersists() async throws {
        let fixture = try await makeFixture()
        _ = try await fixture.client.setCombo(index: 4, combo: comboValue(.a).proto)

        let model = try await loadedModel(fixture)
        XCTAssertEqual(model.rows.map(\.index), [4])

        model.beginEdit(4)
        XCTAssertEqual(model.draftTitle, "Editing slot 4")
        XCTAssertEqual(model.draftPositions, "0, 1", "the form opens on the combo's own chord")
        XCTAssertEqual(model.draftBinding, "A")

        model.setTimeoutMs(300)
        model.setParameter(at: 0, to: Keycode.delete.rawValue)
        await model.save(using: fixture.client)

        XCTAssertNil(model.draft)
        XCTAssertEqual(model.rows.first?.settings, "300 ms window · every layer · prior idle 0 ms · slow release off")

        let stored = try await fixture.client.getCombos().combos.first { $0.index == 4 }?.combo
        XCTAssertEqual(stored?.timeoutMs, 300, "the edit is the keyboard's, re-read over the wire")
        XCTAssertEqual(stored?.binding.param1, Keycode.delete.rawValue)
        XCTAssertEqual(stored?.keyPositions, [0, 1], "an unchanged chord stays as it was")
    }

    func testTheFormDoesNotRewriteAnUntouchedBinding() async throws {
        let fixture = try await makeFixture()
        // A page-prefixed binding, as real firmware spells one: opening the form and
        // saving must not re-encode it into the bare spelling.
        let prefixed = ComboValue(
            keyPositions: [2, 3],
            binding: BindingValue(
                behaviorID: Int32(TemperBehaviour.keyPress.localID),
                param1: HIDUsage.usage(page: HIDUsage.keyboardPage, id: Keycode.q.rawValue),
                param2: 0
            ),
            layers: 0,
            timeoutMs: 50,
            requirePriorIdleMs: 0,
            slowRelease: false
        )
        _ = try await fixture.client.setCombo(index: 0, combo: prefixed.proto)

        let model = try await loadedModel(fixture)
        model.beginEdit(0)
        model.setTimeoutMs(75)
        await model.save(using: fixture.client)

        let stored = try await fixture.client.getCombos().combos.first?.combo
        XCTAssertEqual(
            stored?.binding.param1,
            prefixed.binding.param1,
            "the binding is written back in the spelling the device used"
        )
        XCTAssertEqual(stored?.binding, prefixed.binding.proto)
    }

    // MARK: - Criterion 5: removing persists

    func testRemovingAComboFreesItsSlotAndThePoolStaysSparse() async throws {
        let fixture = try await makeFixture()
        _ = try await fixture.client.setCombo(index: 0, combo: comboValue(.a).proto)
        _ = try await fixture.client.setCombo(index: 5, combo: comboValue(.b).proto)

        let model = try await loadedModel(fixture)
        XCTAssertEqual(model.rows.map(\.index), [0, 5])

        await model.remove(0, using: fixture.client)

        XCTAssertEqual(model.rows.map(\.index), [5], "slot 5 is untouched by slot 0 going away")
        XCTAssertEqual(model.poolIndices, "5")
        XCTAssertEqual(model.poolSummary, "1 of 64 combo slots in use")
        XCTAssertNil(model.notice, "a remove that lands says nothing")

        let pool = try await fixture.client.getCombos()
        XCTAssertEqual(pool.combos.map(\.index), [5])
        XCTAssertEqual(pool.maxCombos, TemperForkPool.comboCapacity, "removing frees a slot, it does not shrink the pool")
    }

    func testRemovingTheLastComboReturnsToTheEmptyState() async throws {
        let fixture = try await makeFixture()
        _ = try await fixture.client.setCombo(index: 0, combo: comboValue(.a).proto)

        let model = try await loadedModel(fixture)
        await model.remove(0, using: fixture.client)

        XCTAssertTrue(model.isEmpty, "the empty card comes back, because the keyboard is empty again")
        XCTAssertTrue(model.canAdd)
        XCTAssertEqual(model.poolIndices, "none")
    }

    // MARK: - The reload seam: secured read, locked keyboard

    /// The route's load is keyed on `session.documentGeneration`, and this is why: a
    /// keyboard that was locked when the route appeared refused `combos.get_combos`
    /// (a secured handler), so the failure is on screen until the unlock publishes a
    /// new readable generation — and the same load then succeeds.
    ///
    /// This drives the session a real route drives, through Demo Mode's own
    /// `startDemo`, so the generation is the app's and not a fixture's.
    func testALockedConnectRecoversWhenTheUnlockPublishesANewGeneration() async throws {
        let session = EditorSession(lockResyncClock: ManualDeadlineScheduler())
        await session.startDemo(
            DemoDeviceOption(
                id: "locked-temper",
                title: "Temper, freshly booted",
                detail: "The Temper with its lock engaged.",
                persona: .faithfulLockedTemper
            )
        )

        let model = CombosModel()
        let client = try XCTUnwrap(session.studioClient)
        XCTAssertEqual(session.documentGeneration, 1, "going live is the first readable generation")

        // The route appeared while the keyboard was locked: every secured read it
        // needs was refused. The catalogue it is handed is the session's, which on a
        // locked keyboard is nothing at all — the descriptions are secured too.
        await model.load(using: client, behaviours: session.behaviourCatalog)
        guard case .failed(let message) = model.state else {
            return XCTFail("a locked keyboard cannot answer combos.get_combos, got \(model.state)")
        }
        XCTAssertTrue(message.contains("locked"), "the failure is the lock, in the user's terms: \(message)")
        XCTAssertTrue(model.rows.isEmpty, "nothing was read, so no slot is shown")

        let generation = session.documentGeneration
        await session.runSyntheticUnlock()
        await expectEventually("the unlock to publish a readable generation") {
            session.documentGeneration == generation + 1
        }
        XCTAssertEqual(
            session.capabilities.combos, .supported,
            "the deferred Capability Probe settled before the generation moved"
        )

        // What `.task(id: session.documentGeneration)` re-runs: the same load, now
        // against a keyboard that answers — with the catalogue the unlock's re-read
        // published before the generation moved.
        await model.load(using: client, behaviours: session.behaviourCatalog)
        XCTAssertEqual(model.state, .ready, "the reload after the unlock reads the combos")
        XCTAssertTrue(model.isEmpty, "a fresh Temper holds no combos")
        XCTAssertEqual(model.pool.capacity, TemperForkPool.comboCapacity, "with the pool's real capacity")
        XCTAssertEqual(model.catalog?.metadata.count, 15, "named from the session's catalogue")
    }

    /// A route whose load failed for the lock recovers on a **second** session too:
    /// the generation is monotonic, so a reconnect is a new reading.
    func testASecondSessionRepublishesTheGeneration() async throws {
        let session = EditorSession(lockResyncClock: ManualDeadlineScheduler())
        await session.startDemo(.temper)
        XCTAssertEqual(session.documentGeneration, 1)
        session.leave()
        await session.startDemo(.temper)
        XCTAssertEqual(session.documentGeneration, 2)

        let model = CombosModel()
        let client = try XCTUnwrap(session.studioClient)
        await model.load(using: client, behaviours: try await client.sessionBehaviourCatalog())
        XCTAssertEqual(model.state, .ready)
        XCTAssertTrue(model.isEmpty)
    }

    // MARK: - Builders

    private func comboValue(_ usage: Keycode) -> ComboValue {
        ComboValue(
            keyPositions: [0, 1],
            binding: TemperBinding.kp(usage).proto.asValue,
            layers: 0,
            timeoutMs: 50,
            requirePriorIdleMs: 0,
            slowRelease: false
        )
    }
}
