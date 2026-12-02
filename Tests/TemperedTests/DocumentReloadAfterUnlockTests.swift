import SwiftProtobuf
import XCTest
@testable import Tempered

/// A route re-reading secured data when the session becomes readable — which is
/// the defect the owner hit on a real keyboard (ticket 17 follow-up 2): "the app
/// asked to unlock, I unlocked and the lock modal went away, but the app still
/// saying 'Keymap could not be read'".
///
/// The chain was all firmware fact and no client bug of the usual kind:
/// `keymap.get_keymap`, `keymap.get_physical_layouts` and
/// `behaviors.get_custom_behaviors` are **secured** handlers, so a locked
/// keyboard refuses them with `UNLOCK_REQUIRED`; the route's `.task` ran once, on
/// appearance, which on a freshly booted keyboard is *before* the unlock; the
/// failed load rendered its failure; and the unlock closed the modal without
/// telling the route that had already asked. Leaving the route and coming back
/// was the only accidental recovery.
///
/// So the session publishes one monotonic `documentGeneration`, bumped when it
/// becomes readable, and every secured-data route loads keyed on it
/// (`.task(id: session.documentGeneration)`). These tests drive that contract
/// without a window: they assert the generation moves exactly once per transition
/// (and not while a read could only be refused), and that a load taken at that
/// point reaches real state.
///
/// The device side is the two faithful personas: `silentLockTemper` — the
/// keyboard that changes its lock state and announces nothing, exactly the
/// owner's — and `faithfulLockedTemper`, which announces. The time side is
/// `ManualDeadlineScheduler`, so "one resync interval later" is fired by hand and
/// nothing sleeps for a real second.
@MainActor
final class DocumentReloadAfterUnlockTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A session connected over the BLE seam to a Synthetic Device, with the
    /// lock-state re-read's clock in the test's hand and a frame counter on the
    /// link.
    private struct Fixture {
        let session: EditorSession
        let device: SyntheticDeviceSession
        let counting: CountingTransport
        let clock: ManualDeadlineScheduler
    }

    private func makeFixture(persona: SyntheticDevicePersona) async -> Fixture {
        let device = SyntheticDeviceSession(persona: persona)
        let counting = CountingTransport(wrapping: device.clientTransport)
        let driver = FakeBLEDriver()
        driver.connectResult = .success(counting)

        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        let clock = ManualDeadlineScheduler()
        let session = EditorSession(
            discovery: discovery,
            lockResyncClock: clock,
            lockResyncInterval: .seconds(1)
        )

        let id = UUID()
        discovery.startScan()
        driver.advertise(.studioKeyboard(id: id, name: "RanTemper"))
        await expectEventually("RanTemper to be listed") { discovery.keyboards.count == 1 }

        await session.connectBLE(BLEKeyboard(id: id, name: "RanTemper", signalStrength: -50))
        return Fixture(session: session, device: device, counting: counting, clock: clock)
    }

    // MARK: - Counting what reached the device

    /// How many requests reached the device as a whole — the count every "how
    /// many rounds did the client cost" assertion is made on.
    private func requests(_ fixture: Fixture, matching predicate: (Zmk_Studio_Request) -> Bool) async -> Int {
        await fixture.device.device.requestLog.filter(predicate).count
    }

    /// `keymap.get_keymap` requests the device was asked to answer — including the
    /// ones it refused while locked, because a refusal is a request the session
    /// spent. Counted at the device rather than inferred, so "no reload" is a fact
    /// about the wire.
    private func keymapReads(_ fixture: Fixture) async -> Int {
        await requests(fixture) { request in
            guard case .keymap(let keymap)? = request.subsystem,
                  case .getKeymap? = keymap.requestType
            else { return false }
            return true
        }
    }

    /// `behaviors.get_custom_behaviors` requests, by the same rule: the secured
    /// read the Behaviours route's pool comes from.
    private func poolReads(_ fixture: Fixture) async -> Int {
        await requests(fixture) { request in
            guard case .behaviors(let behaviors)? = request.subsystem,
                  case .getCustomBehaviors? = behaviors.requestType
            else { return false }
            return true
        }
    }

    /// What `KeymapRouteView`'s `.task(id: session.documentGeneration)` does with
    /// the window taken out: a load, run again whenever the generation changes.
    ///
    /// Spelled out here rather than assumed, because it is the whole fix: the view
    /// performs no protocol work of its own, it just hands the model this call.
    ///
    /// The catalogue is the **session's** (`session.behaviourCatalog`), exactly as
    /// `KeymapCanvasView` passes it — never a second read of the keyboard's behaviour
    /// metadata. That distinction matters on a locked keyboard: there is no catalogue in
    /// hand yet (the descriptions are secured, so the read was refused), and a helper that
    /// re-read them would fail at the call site instead of drawing the document the route
    /// really has. After the unlock the session's own re-read has landed before the
    /// generation moves, so the reload below is handed the full catalogue.
    private func loadKeymapRoute(_ session: EditorSession, into model: KeymapModel) async throws {
        let client = try XCTUnwrap(session.studioClient, "a route cannot load without a live client")
        await model.load(
            using: client,
            profile: session.deviceProfile,
            behaviours: session.behaviourCatalog
        )
    }

    // MARK: - The owner's keyboard: unlocked, announced to nobody

    /// The regression test for the reported defect, on the persona that models the
    /// owner's keyboard: locked at connect, so the route's first load fails with
    /// `UNLOCK_REQUIRED` and the canvas shows the failure; then the keyboard is
    /// unlocked **without announcing it**; then one resync interval fires, and the
    /// load the route keys on the generation reads the keymap it could not read
    /// before.
    func testAnUnannouncedUnlockMakesTheKeymapReadableAgain() async throws {
        let fixture = await makeFixture(persona: .silentLockTemper)
        let model = KeymapModel()

        XCTAssertEqual(
            fixture.session.documentGeneration, 1,
            "going live is the session's first readable generation"
        )

        // The route appears while the keyboard is locked — `core.get_device_info`
        // and `core.get_lock_state` answered, everything secured did not.
        try await loadKeymapRoute(fixture.session, into: model)
        guard case .failed(let firstFailure) = model.state else {
            return XCTFail("a locked keyboard cannot answer keymap.get_keymap, got \(model.state)")
        }
        XCTAssertTrue(firstFailure.contains("locked"), "the failure is the lock, in the user's terms: \(firstFailure)")
        XCTAssertNil(model.document, "nothing was read, so there is no document to draw")

        let readsWhileLocked = await keymapReads(fixture)
        XCTAssertEqual(
            readsWhileLocked, 0,
            "the load never reached keymap.get_keymap: keymap.get_physical_layouts is refused first"
        )

        // The owner presses `&studio_unlock`. This device flips its lock state and
        // says nothing, so nothing can have moved yet.
        await fixture.device.simulateUnlockGesture()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(fixture.session.lockState, .locked, "unannounced: the session has not learned it yet")
        XCTAssertEqual(
            fixture.session.documentGeneration, 1,
            "a keyboard that is still believed locked has not become readable"
        )

        // One interval later the session asks, and the answer makes the session
        // readable — the generation moves, which is what re-runs the route's task.
        await fixture.clock.fireAll()
        await expectEventually("the session to publish a readable generation") {
            fixture.session.documentGeneration == 2
        }
        XCTAssertEqual(fixture.session.lockState, .unlocked)

        try await loadKeymapRoute(fixture.session, into: model)

        guard case .ready(let document) = model.state else {
            return XCTFail("the reload after the unlock must read the keymap, got \(model.state)")
        }
        XCTAssertEqual(document.layers.count, 7, "the Temper's seven bound layers")
        XCTAssertEqual(
            document.layers.map(\.displayName),
            ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"]
        )
        XCTAssertEqual(document.geometry.keycaps.count, 36, "the device's own Physical Layout, not a bundled copy")
        XCTAssertEqual(model.activeLayer?.displayName, "KEY", "a reload lands on the base layer")
        XCTAssertEqual(document.label(forKey: 0, in: try XCTUnwrap(model.activeLayer)).primary, "Q")

        let readsAfterReload = await keymapReads(fixture)
        XCTAssertEqual(readsAfterReload, readsWhileLocked + 1, "one reload is one keymap.get_keymap")
    }

    /// The announcing path is not regressed by the reload: the same load that fails
    /// while locked succeeds once the announcement is applied, and no interval has
    /// to elapse — the generation is bumped by the announcement's own path.
    func testAnAnnouncedUnlockMakesTheKeymapReadableJustTheSame() async throws {
        let fixture = await makeFixture(persona: .faithfulLockedTemper)
        let model = KeymapModel()

        try await loadKeymapRoute(fixture.session, into: model)
        guard case .failed = model.state else {
            return XCTFail("a locked keyboard refuses the keymap, got \(model.state)")
        }
        let generation = fixture.session.documentGeneration
        let readsWhileLocked = await keymapReads(fixture)
        fixture.counting.reset()

        // This device announces, so nothing has to be asked: the notification is
        // applied the moment it lands.
        await fixture.device.simulateUnlockGesture()
        await expectEventually("the announcement to publish a readable generation") {
            fixture.session.documentGeneration == generation + 1
        }
        XCTAssertEqual(fixture.clock.armedCount, 0, "an announced unlock disarms the poll")

        try await loadKeymapRoute(fixture.session, into: model)
        guard case .ready(let document) = model.state else {
            return XCTFail("the reload after the announcement must read the keymap, got \(model.state)")
        }
        XCTAssertEqual(document.layers.count, 7)
        let readsAfterReload = await keymapReads(fixture)
        XCTAssertEqual(readsAfterReload, readsWhileLocked + 1)
    }

    // MARK: - A locked keyboard is not reloaded

    /// Asking a still-locked keyboard again is pointless — the read can only be
    /// refused — so the poll must not move the generation, and the route must not
    /// be sent round a second time.
    func testAStillLockedKeyboardCostsNoReload() async throws {
        let fixture = await makeFixture(persona: .silentLockTemper)
        let model = KeymapModel()

        try await loadKeymapRoute(fixture.session, into: model)
        guard case .failed = model.state else {
            return XCTFail("a locked keyboard refuses the keymap, got \(model.state)")
        }
        let generation = fixture.session.documentGeneration
        let readsWhileLocked = await keymapReads(fixture)

        // Two intervals of re-reads, both answered "still locked".
        await fixture.clock.fireAll()
        await fixture.clock.fireAll()

        XCTAssertTrue(fixture.session.isLocked)
        XCTAssertEqual(
            fixture.session.documentGeneration, generation,
            "a locked session never becomes readable, so nothing re-runs"
        )
        let readsAfterPolling = await keymapReads(fixture)
        XCTAssertEqual(
            readsAfterPolling, readsWhileLocked,
            "no extra keymap.get_keymap: the only reason a route would reload is missing"
        )
        if case .failed = model.state {} else {
            XCTFail("the canvas is still showing what the locked load found, got \(model.state)")
        }
    }

    // MARK: - The Behaviours route reads secured data too

    /// `behaviors.get_custom_behaviors` is secured as well, so the pool has exactly
    /// the same defect and exactly the same fix: the route that could not read it
    /// while locked reads real availability after the unlock.
    func testTheBehavioursPoolIsReadableAfterTheSameUnlock() async throws {
        let fixture = await makeFixture(persona: .silentLockTemper)
        let gateway = try XCTUnwrap(
            fixture.session.behaviourGateway,
            "the route is built from the session's client"
        )
        let model = BehavioursModel(gateway: gateway)

        // While locked the route is closed, so its `.task` has not even run; when
        // it does run (or when it ran against a keyboard that locked after it
        // opened) the read is refused.
        await model.load()
        XCTAssertFalse(model.hasLoaded, "nothing was read")
        XCTAssertEqual(model.notice?.code, "UNLOCK_REQUIRED", "the refusal is the lock, with the protocol's own code")
        let generation = fixture.session.documentGeneration
        let readsWhileLocked = await poolReads(fixture)
        XCTAssertEqual(
            readsWhileLocked, 2,
            "the connect-time Capability Probe, then the route's refused load"
        )

        await fixture.device.simulateUnlockGesture()
        await fixture.clock.fireAll()
        await expectEventually("the session to publish a readable generation") {
            fixture.session.documentGeneration == generation + 1
        }

        // The ordering the bump is placed for: by the time a route keyed on the
        // generation runs, the deferred probes have settled — so the Behaviours
        // route is open and knows it is open.
        XCTAssertFalse(fixture.session.capabilities.awaitsUnlock, "the probes settled before the bump")
        XCTAssertEqual(fixture.session.capabilities.customBehaviors, .supported)
        XCTAssertEqual(fixture.session.availability.enabledRoutes, ExpectedRoutes.forkOverBluetooth)

        // Counted from here: the unlock itself read the pool once, settling the
        // deferred capability probe, and that is not the route's reload.
        let readsAfterUnlock = await poolReads(fixture)
        XCTAssertEqual(readsAfterUnlock, readsWhileLocked + 1, "the deferred probe, and nothing else")

        await model.load()
        XCTAssertTrue(model.hasLoaded)
        XCTAssertNil(model.notice, "the refusal is gone because the read succeeded")
        XCTAssertTrue(model.rows.isEmpty, "every slot boots unclaimed, so the pool lists nothing")
        XCTAssertEqual(
            model.availability.map(\.summary),
            ["8 of 8 hold-tap slots free", "4 of 4 sticky-key slots free"],
            "the pool the keyboard reported, in its own numbers"
        )
        let readsAfterReload = await poolReads(fixture)
        XCTAssertEqual(readsAfterReload, readsAfterUnlock + 1, "one reload is one get_custom_behaviors")
    }

    // MARK: - One transition, one reload

    /// No reload storm: one unlock is one generation bump, so a route re-runs its
    /// load once. The device is the witness — the session itself reads no keymap,
    /// and the one load the route runs is one bounded round of requests.
    func testOneUnlockPublishesOneGenerationAndOneReload() async throws {
        let fixture = await makeFixture(persona: .silentLockTemper)
        let model = KeymapModel()

        try await loadKeymapRoute(fixture.session, into: model)
        guard case .failed = model.state else {
            return XCTFail("a locked keyboard refuses the keymap, got \(model.state)")
        }
        let generation = fixture.session.documentGeneration
        let readsWhileLocked = await keymapReads(fixture)

        // The unlock, as the wire saw it: the poll's unsecured read, the two
        // deferred probes, then the behaviour metadata the lock refused at connect
        // (one list, one description per behaviour). No keymap read — noticing an
        // unlock is not a document load.
        fixture.counting.reset()
        await fixture.device.simulateUnlockGesture()
        await fixture.clock.fireAll()
        await expectEventually("the unlock to make the session readable") {
            fixture.session.documentGeneration == generation + 1
        }
        let framesSpentNoticing = fixture.counting.writeCount
        XCTAssertEqual(
            framesSpentNoticing, 3 + 16,
            "one lock read, two probes, and the catalogue the lock refused: 1 list + 15 descriptions"
        )

        // The poll's read is published on the lock-state stream *and* applied by
        // the poll itself, so the same `.unlocked` is applied twice. The second
        // application must not be a second transition — this sleep gives it the
        // chance to be one.
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(
            fixture.session.documentGeneration, generation + 1,
            "one unlock transition, one bump — however many times the answer arrives"
        )
        let readsBeforeReload = await keymapReads(fixture)
        XCTAssertEqual(
            readsBeforeReload, readsWhileLocked,
            "the session issues no keymap.get_keymap by itself"
        )

        // The one reload the route runs is the **document** half: the layouts and the
        // keymap. The descriptions were the session's, read once when the unlock made them
        // answerable and handed to the route here — a route that re-read them would be the
        // per-route cost ticket 10's follow-up removed.
        fixture.counting.reset()
        try await loadKeymapRoute(fixture.session, into: model)
        guard case .ready(let document) = model.state else {
            return XCTFail("expected a ready document, got \(model.state)")
        }
        XCTAssertEqual(fixture.counting.writeCount, 2, "the layouts and the keymap, and no description round")
        XCTAssertEqual(document.behaviours.count, 15, "named from the session's catalogue")
        let readsAfterReload = await keymapReads(fixture)
        XCTAssertEqual(readsAfterReload, readsWhileLocked + 1, "exactly one keymap.get_keymap")
    }

    // MARK: - The generation itself

    /// The generation is monotonic and means one thing: the session can be read.
    /// Going live is the first reading, leaving is not a reading, and a second
    /// session is a new one even against the same keyboard.
    func testEachLiveSessionIsANewReadableGeneration() async {
        let session = EditorSession(lockResyncClock: ManualDeadlineScheduler())
        XCTAssertEqual(session.documentGeneration, 0, "nothing is readable before a session connects")

        await session.startDemo(.temper)
        XCTAssertEqual(session.documentGeneration, 1, "a live session is a readable one")

        session.leave()
        XCTAssertEqual(
            session.documentGeneration, 1,
            "ending a session reloads nothing: there is no client to read with"
        )

        await session.startDemo(.stockUpstream)
        XCTAssertEqual(
            session.documentGeneration, 2,
            "a second session is a new document, and the counter never resets"
        )
    }

    /// A locked demo — the persona whose probes answer while locked — still bumps
    /// on its unlock, so Demo Mode can walk the same flow the owner's keyboard did.
    func testAnUnlockedDemoPublishesExactlyOneReadableGeneration() async {
        let clock = ManualDeadlineScheduler()
        let session = EditorSession(lockResyncClock: clock, lockResyncInterval: .seconds(1))

        await session.startDemo(
            DemoDeviceOption(
                id: "silent-temper",
                title: "Temper, silently unlocking",
                detail: "The Temper with its lock engaged, changing state without announcing it.",
                persona: .silentLockTemper
            )
        )
        XCTAssertEqual(session.documentGeneration, 1)
        XCTAssertTrue(session.isLocked)

        // Still locked: the re-read answers "locked" and nothing moves.
        await clock.fireAll()
        XCTAssertEqual(session.documentGeneration, 1)

        // The demo's own gesture re-reads, and that answer is the transition.
        await session.runSyntheticUnlock()
        await expectEventually("the demo's unlock to publish a readable generation") {
            session.documentGeneration == 2
        }
        XCTAssertEqual(session.capabilities.combos, .supported, "the probes settled before the bump")
        XCTAssertTrue(clock.armedTimeouts.isEmpty)
    }
}
