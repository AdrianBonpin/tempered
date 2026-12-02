import Foundation
import SwiftProtobuf
import XCTest
@testable import Tempered

/// The handshake's **behaviour-metadata read**: what it publishes, what a refusal
/// looks like, and the race it can lose.
///
/// The spec says the connect sequence "loads behaviour metadata via `list_all_behaviors`
/// + `getBehaviorDetails`", and ticket 10's follow-up moved that read into
/// `EditorSession.begin` because three readers — the canvas's keycap labels, the
/// Behaviour Picker and the Combos route's form — were each paying for it. Three
/// facts came with the move, and none of them had a test:
///
/// 1. the read is the handshake's **last** step, after the session is live, so the
///    canvas paints from the keymap it has and applies the catalogue when
///    `behaviourGeneration` moves — a counter separate from `documentGeneration`,
///    because that one re-reads the keymap and this must not;
/// 2. a refusal is **published** (`behaviourCatalogFailure`) rather than swallowed
///    into an empty catalogue, and the next successful read clears it;
/// 3. a catalogue that lands **while a route's load is awaiting the keymap** survives
///    the load that had captured `nil` (`5a18ce9`). It was a race, and a green suite
///    was luck, so the losing order is constructed here rather than hoped for;
/// 4. a list whose **every** description was refused is the signature of a locked
///    keyboard — the list is unsecured, the descriptions are not — and is published as
///    that refusal rather than as an empty catalogue. A *partial* catalogue is still
///    applied: some answers prove the keyboard describes itself, and the ids that
///    answered are worth drawing. The boundary is pinned either side (section 2b).
///
/// The device is the Synthetic Temper and the failures are scripted at the transport,
/// which is the seam the app ships (spec seam 2): `InterceptingTransport` answers the
/// one request a test is about, and `HoldingTransport` parks the one request whose
/// arrival order the test has to choose.
@MainActor
final class BehaviourHandshakeTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - The session, over the same connect sequence Demo Mode runs

    /// A live session over a Synthetic Device, reached through the BLE seam so the
    /// test can see the device as well as the session — the transport is the one the
    /// driver hands back, wrapped or not.
    ///
    /// `connectBLE` and `startDemo` are one method underneath (`EditorSession.begin`),
    /// which `EditorSessionTests` pins for the demo path; this file needs the device
    /// handle, and only the seam gives a test one.
    private struct LinkedSession {
        let session: EditorSession
        let device: SyntheticDeviceSession
        let clock: ManualDeadlineScheduler
    }

    private func connect(
        persona: SyntheticDevicePersona,
        wrapping: ((any Transport) -> any Transport)? = nil
    ) async -> LinkedSession {
        let device = SyntheticDeviceSession(persona: persona)
        let link: any Transport = wrapping?(device.clientTransport) ?? device.clientTransport

        let driver = FakeBLEDriver()
        driver.connectResult = .success(link)
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        let clock = ManualDeadlineScheduler()
        let session = EditorSession(
            discovery: discovery,
            lockResyncClock: clock,
            lockResyncInterval: .seconds(1)
        )

        let id = UUID()
        discovery.startScan()
        driver.advertise(.studioKeyboard(id: id))
        await expectEventually("RanTemper to be listed") { discovery.keyboards.count == 1 }
        await session.connectBLE(BLEKeyboard(id: id, name: "RanTemper", signalStrength: -50))

        return LinkedSession(session: session, device: device, clock: clock)
    }

    /// `behaviors.list_all_behaviors` and `behaviors.get_behavior_details` requests the
    /// device was asked to answer — counted at the device, so "the handshake paid once
    /// and no route asked again" is a fact about the wire.
    private func behaviourReads(_ linked: LinkedSession) async -> (lists: Int, details: Int) {
        let log = await linked.device.device.requestLog
        var lists = 0
        var details = 0
        for request in log {
            guard case .behaviors(let behaviors) = request.subsystem else { continue }
            switch behaviors.requestType {
            case .listAllBehaviors?: lists += 1
            case .getBehaviorDetails?: details += 1
            default: break
            }
        }
        return (lists, details)
    }

    // MARK: - 1. The handshake reads it, and both routes are handed it

    /// The catalogue arrives as session state, and the two routes that need it are
    /// **handed** it: the canvas names its keycaps from it and the Combos route names
    /// the bindings it lists. Nothing here reads the metadata a second time.
    func testTheHandshakeReadsTheCatalogueAndHandsItToBothRoutes() async throws {
        let linked = await connect(persona: .temper)
        XCTAssertEqual(linked.session.phase, .connected)

        XCTAssertNil(linked.session.behaviourCatalogFailure, "the Temper describes its behaviours")
        let catalog = try XCTUnwrap(
            linked.session.behaviourCatalog,
            "the handshake's last step publishes the catalogue it read"
        )
        XCTAssertEqual(catalog.metadata.count, 15, "the Temper's built-in behaviour table")
        XCTAssertEqual(catalog.metadata[0]?.displayName, "Key Press")
        XCTAssertEqual(catalog.metadata[7]?.displayName, "Mod Tap")

        XCTAssertEqual(
            linked.session.behaviourGeneration, 1,
            "one read, one move of the counter a route applies a late catalogue on"
        )
        XCTAssertEqual(
            linked.session.documentGeneration, 1,
            "becoming live is the document generation's one bump: reading metadata is not a re-read of the keymap"
        )

        let client = try XCTUnwrap(linked.session.studioClient)

        // What `KeymapRouteView`'s `.task` does with the window taken out: one load,
        // given the session's profile and the session's catalogue.
        let canvas = KeymapModel()
        await canvas.load(
            using: client,
            profile: linked.session.deviceProfile,
            behaviours: linked.session.behaviourCatalog,
            modifierDisplay: .text
        )
        let document = try XCTUnwrap(canvas.document, "the canvas drew: \(canvas.state)")
        XCTAssertEqual(document.behaviours.count, 15)
        let base = try XCTUnwrap(document.layer(id: 0))
        XCTAssertEqual(document.label(forKey: 0, in: base).primary, "Q", "a plain key, named")
        XCTAssertEqual(
            document.label(forKey: 10, in: base).secondary,
            "MT LGUI",
            "a mod-tap's hold, named from the same metadata"
        )

        // …and `CombosView`'s: the pool is the keyboard's, and the form's vocabulary is
        // the catalogue the session handed over.
        let combos = CombosModel()
        await combos.load(using: client, behaviours: linked.session.behaviourCatalog)
        XCTAssertEqual(combos.state, .ready)
        XCTAssertEqual(combos.catalog?.metadata.count, 15)
        XCTAssertEqual(combos.document?.behaviours.count, 15)
    }

    /// The reason the read lives in the handshake: a session pays for it **once**. The
    /// device is the witness — one `list_all_behaviors` and one `get_behavior_details`
    /// per listed behaviour, and the two route loads above add none.
    func testTheHandshakePaysForTheBehaviourMetadataOnceAndNoRouteAsksAgain() async throws {
        let linked = await connect(persona: .temper)
        let afterHandshake = await behaviourReads(linked)
        XCTAssertEqual(afterHandshake.lists, 1, "one list, in the handshake")
        XCTAssertEqual(
            afterHandshake.details, 15,
            "one description per listed behaviour, and the protocol has no batch form"
        )

        let client = try XCTUnwrap(linked.session.studioClient)
        let canvas = KeymapModel()
        await canvas.load(
            using: client,
            profile: linked.session.deviceProfile,
            behaviours: linked.session.behaviourCatalog,
            modifierDisplay: .text
        )
        let combos = CombosModel()
        await combos.load(using: client, behaviours: linked.session.behaviourCatalog)

        let afterRoutes = await behaviourReads(linked)
        XCTAssertEqual(afterRoutes.lists, afterHandshake.lists, "a route that asks again is the old defect")
        XCTAssertEqual(afterRoutes.details, afterHandshake.details, "no per-route detail round either")
    }

    // MARK: - 2. A refusal is published, and the next read clears it

    /// A one-way script switch, read from the transport's own thread: the test closes
    /// it for the handshake's read and opens it before the unlock, which is the one way
    /// to prove both halves of "published, then cleared" without a second session.
    private final class RefusalSwitch: @unchecked Sendable {
        private let lock = NSLock()
        private var refusing: Bool

        init(refusing: Bool) {
            self.refusing = refusing
        }

        var isRefusing: Bool {
            lock.withLock { refusing }
        }

        func stopRefusing() {
            lock.withLock { refusing = false }
        }
    }

    /// A keyboard that refuses `list_all_behaviors` says so **on screen**: the typed
    /// error is published, the keycaps keep their raw `#id` labels meanwhile, and the
    /// re-read after the unlock clears it and names them.
    ///
    /// The refusal is scripted rather than taken from a persona because it has to be.
    /// `list_all_behaviors` is one of the three **unsecured** tags, so even the
    /// faithful locked persona answers it; only `get_behavior_details` is secured. So a
    /// keyboard that refuses the *list* is a device shape no preset models, and the
    /// honest fixture is the transport. (A refused description is a failure only when
    /// **every** description is refused — the lock's signature, pinned in section 2b
    /// below; one of them is a per-behaviour gap and deliberately tolerated.)
    func testARefusedBehaviourListIsPublishedAndClearedByTheNextRead() async throws {
        let refusing = RefusalSwitch(refusing: true)
        let linked = await connect(persona: .lockedTemper) { transport in
            InterceptingTransport(wrapping: transport) { request in
                guard case .behaviors(let behaviors) = request.subsystem,
                      case .listAllBehaviors? = behaviors.requestType,
                      refusing.isRefusing
                else { return nil }
                return StudioReply.error(.rpcNotFound, requestID: request.requestID)
            }
        }
        let session = linked.session
        XCTAssertEqual(session.phase, .connected, "a refused behaviour list is not a refused session")

        XCTAssertEqual(
            session.behaviourCatalogFailure,
            .rpcNotFound,
            "the typed refusal is published, not swallowed into an empty catalogue"
        )
        XCTAssertEqual(session.behaviourCatalogFailure?.protocolCode, "RPC_NOT_FOUND")
        XCTAssertEqual(
            session.behaviourCatalogFailure?.userFacing(.behaviourList),
            "This keyboard does not implement the behaviour list, so its keycaps keep raw ids."
        )
        XCTAssertNil(session.behaviourCatalog, "nothing was read, and nothing is invented")
        XCTAssertEqual(
            session.behaviourGeneration, 1,
            "the counter still moves, so a route applies the state the read actually produced"
        )

        // What the Keymap route draws while the refusal stands: the ids the device
        // sent, and — through `behaviourCatalogFailure` — the sentence that says why.
        let client = try XCTUnwrap(session.studioClient)
        let canvas = KeymapModel()
        await canvas.load(
            using: client,
            profile: session.deviceProfile,
            behaviours: session.behaviourCatalog
        )
        let unread = try XCTUnwrap(canvas.document, "the keymap itself was read: \(canvas.state)")
        let base = try XCTUnwrap(unread.layer(id: 0))
        XCTAssertEqual(unread.label(forKey: 0, in: base).primary, "#0", "a raw id, because nothing named it")

        // A later read succeeds. The unlock is what triggers it — the lock is the one
        // reason a metadata read is retried — and the switch is opened first so the
        // re-read can answer.
        refusing.stopRefusing()
        await linked.device.simulateUnlockGesture()
        await linked.clock.fireAll()
        await expectEventually("the unlock's re-read to clear the refusal") {
            session.behaviourCatalogFailure == nil && session.behaviourCatalog != nil
        }

        XCTAssertEqual(
            session.behaviourCatalog?.metadata.count, 15,
            "the second read is the catalogue the keyboard always had"
        )
        XCTAssertEqual(session.behaviourGeneration, 2, "one more read, one more move")
        let reads = await behaviourReads(linked)
        XCTAssertEqual(
            reads.lists, 1,
            "the refusal was answered at the transport, so the device saw exactly one list request: the re-read"
        )
        XCTAssertEqual(reads.details, 15, "and that read described every behaviour")

        // The route's `.task(id: session.behaviourGeneration)` re-applies it: the same
        // canvas, loaded again as a view would, now names its keycaps.
        await canvas.load(
            using: client,
            profile: session.deviceProfile,
            behaviours: session.behaviourCatalog
        )
        let named = try XCTUnwrap(canvas.document, "the reload: \(canvas.state)")
        let namedBase = try XCTUnwrap(named.layer(id: 0))
        XCTAssertEqual(named.label(forKey: 0, in: namedBase).primary, "Q")
    }

    // MARK: - 2b. The all-refused catalogue: the locked keyboard's signature
    //
    // The two behaviours tags are gated **differently** on real firmware, and that
    // asymmetry is what made this defect invisible: `list_all_behaviors` is one of
    // exactly three unsecured tags, so a locked keyboard answers it, and
    // `get_behavior_details` is secured, so it refuses every description. A loader that
    // tolerated each refusal on its own therefore returned `0` descriptions as a
    // **success**, the session published "nothing went wrong", and the canvas said
    // `#id` for the whole session with no sentence beside it.
    //
    // The boundary the four tests below pin: a list that named behaviours **and** not one
    // description is a failure (it is the lock); anything else — every description, or
    // some of them — is a catalogue.

    /// The regression test, on the persona that models the real handler table: a locked
    /// Temper answers the list and refuses all fifteen descriptions. The session must
    /// **say so**, because that typed failure is both the notice on screen and the
    /// condition the post-unlock re-read is gated on.
    func testALockedTemperReportsAnAllRefusedCatalogueAsTheLockItIs() async throws {
        let linked = await connect(persona: .faithfulLockedTemper)
        let session = linked.session
        XCTAssertEqual(session.phase, .connected, "a refused catalogue is not a refused session")

        XCTAssertEqual(
            session.behaviourCatalogFailure,
            .unlockRequired,
            "a list with no descriptions is the keyboard's own refusal, not an empty catalogue"
        )
        XCTAssertEqual(session.behaviourCatalogFailure?.protocolCode, "UNLOCK_REQUIRED")
        XCTAssertEqual(
            session.behaviourCatalogFailure?.userFacing(.behaviourList),
            "The keyboard is locked, so it would not describe its behaviours. They are described once it is unlocked."
        )
        XCTAssertNil(
            session.behaviourCatalog,
            "an all-refused catalogue is published as nothing, never as an empty success the picker draws"
        )
        XCTAssertEqual(
            session.behaviourGeneration,
            1,
            "the counter still moves, so a route applies the state the read actually produced"
        )

        // The device is the witness of *why* this is the lock: the unsecured tag answered,
        // every secured one did not, and the request count is the same either way.
        let reads = await behaviourReads(linked)
        XCTAssertEqual(
            reads.lists, 1,
            "list_all_behaviors is one of the three unsecured tags, so a locked keyboard answers it"
        )
        XCTAssertEqual(
            reads.details, 15,
            "get_behavior_details is secured, so all fifteen were asked for and all fifteen were refused"
        )
    }

    /// The same defect at the transport seam, where the test can also see the canvas:
    /// a keyboard that lists its behaviours and describes **none** of them. That is the
    /// device shape above — with a readable keymap, which a locked Temper does not have
    /// (its keymap reads are secured too), and which the canvas needs in order to draw
    /// anything at all.
    func testACatalogueWithNoDescriptionsIsAFailureAndItsCanvasKeepsRawIDs() async throws {
        let linked = await connect(persona: .temper) { transport in
            InterceptingTransport(wrapping: transport) { request in
                guard case .behaviors(let behaviors) = request.subsystem,
                      case .getBehaviorDetails? = behaviors.requestType
                else { return nil }
                return StudioReply.error(.unlockRequired, requestID: request.requestID)
            }
        }
        let session = linked.session

        XCTAssertEqual(session.behaviourCatalogFailure, .unlockRequired)
        XCTAssertNil(session.behaviourCatalog)

        // The canvas as the route draws it while the notice stands: the ids the device
        // sent, its keymap, and no names — because the catalogue is nothing, not empty.
        let client = try XCTUnwrap(session.studioClient)
        let canvas = KeymapModel()
        await canvas.load(
            using: client,
            profile: session.deviceProfile,
            behaviours: session.behaviourCatalog
        )
        let document = try XCTUnwrap(canvas.document, "the keymap itself was read: \(canvas.state)")
        XCTAssertEqual(document.behaviours.count, 0, "nothing was described, so the picker lists nothing")
        let base = try XCTUnwrap(document.layer(id: 0))
        XCTAssertEqual(document.label(forKey: 0, in: base).primary, "#0", "a plain key, unnamed")
        XCTAssertEqual(document.label(forKey: 30, in: base).primary, "#6", "a layer-tap, unnamed")
    }

    /// The unlock is the retry — there is no poll and no retry loop — and this is the
    /// persona that proves it: the keyboard changes its lock state and **announces
    /// nothing**, so the only thing that can notice is the session's own re-read of
    /// `core.get_lock_state`, one interval later. The re-read of the catalogue hangs off
    /// that transition, and only when the first read failed.
    func testTheAllRefusedCatalogueIsRereadAfterAnUnannouncedUnlockAndNamesTheKeycaps() async throws {
        let linked = await connect(persona: .silentLockTemper)
        let session = linked.session

        // Locked at connect: the precondition, and the refusal the notice is made of.
        XCTAssertEqual(session.behaviourCatalogFailure, .unlockRequired)
        XCTAssertNil(session.behaviourCatalog)
        let readsWhileLocked = await behaviourReads(linked)
        XCTAssertEqual(readsWhileLocked.lists, 1)
        XCTAssertEqual(readsWhileLocked.details, 15, "asked for, refused, and not one of them described")

        // The user does the `studio_unlock` gesture. This device says nothing, so nothing
        // has moved yet and nothing has been re-read.
        await linked.device.simulateUnlockGesture()
        XCTAssertTrue(session.isLocked, "unannounced: the session has not learned it yet")
        XCTAssertEqual(
            session.behaviourGeneration, 1,
            "a read that could only be refused is not attempted"
        )

        // One interval later the session asks, and the answer settles the deferred probes
        // **and** re-reads the catalogue the lock refused — then publishes the readable
        // generation, which is the order the routes depend on.
        await linked.clock.fireAll()
        await expectEventually("the unlock to re-read the catalogue and publish a readable generation") {
            session.documentGeneration == 2
        }

        XCTAssertEqual(
            session.behaviourCatalogFailure, nil,
            "the next successful read clears the notice"
        )
        XCTAssertEqual(session.behaviourGeneration, 2, "one more read, one more move")
        XCTAssertEqual(session.behaviourCatalog?.metadata.count, 15, "the catalogue the keyboard always had")
        XCTAssertEqual(session.behaviourCatalog?.metadata[0]?.displayName, "Key Press")

        let readsAfterUnlock = await behaviourReads(linked)
        XCTAssertEqual(readsAfterUnlock.lists, 2, "the connect-time read, and the one the unlock paid for")
        XCTAssertEqual(readsAfterUnlock.details, 30, "fifteen refused, then fifteen described")

        // What the route draws now: the canvas the `.task(id: behaviourGeneration)`
        // reloads, naming its keycaps from the catalogue that landed.
        let client = try XCTUnwrap(session.studioClient)
        let canvas = KeymapModel()
        await canvas.load(
            using: client,
            profile: session.deviceProfile,
            behaviours: session.behaviourCatalog
        )
        guard case .ready(let document) = canvas.state else {
            return XCTFail("the reload after the unlock must read the keymap, got \(canvas.state)")
        }
        let base = try XCTUnwrap(document.layer(id: 0))
        XCTAssertEqual(document.label(forKey: 0, in: base).primary, "Q", "named once the catalogue answered")
    }

    /// The other side of the boundary: **some** descriptions answering is a usable
    /// catalogue. The tolerance is kept deliberately — the ids that answered are worth
    /// drawing, and their ids name their keys — so only "the list named behaviours and not
    /// one was described" becomes a failure. A keyboard that describes three of fifteen
    /// is not locked; it has three behaviours this client can show.
    func testAPartiallyDescribedCatalogueIsAppliedAndIsNotAFailure() async throws {
        let answered: Set<UInt32> = [0, 1, 7]
        let linked = await connect(persona: .temper) { transport in
            InterceptingTransport(wrapping: transport) { request in
                guard case .behaviors(let behaviors) = request.subsystem,
                      case .getBehaviorDetails(let details)? = behaviors.requestType,
                      !answered.contains(details.behaviorID)
                else { return nil }
                return StudioReply.error(.rpcNotFound, requestID: request.requestID)
            }
        }
        let session = linked.session

        XCTAssertNil(
            session.behaviourCatalogFailure,
            "three descriptions out of fifteen is a partial catalogue, not a refusal"
        )
        let catalog = try XCTUnwrap(session.behaviourCatalog)
        XCTAssertEqual(catalog.metadata.count, 3, "the descriptions that answered, and only those")
        XCTAssertEqual(catalog.metadata[0]?.displayName, "Key Press")
        XCTAssertEqual(session.behaviourGeneration, 1)

        // The canvas keeps both halves: the named ones named, the refused ones raw. A
        // tolerance that dropped the whole catalogue instead would lose the three.
        let client = try XCTUnwrap(session.studioClient)
        let canvas = KeymapModel()
        await canvas.load(
            using: client,
            profile: session.deviceProfile,
            behaviours: catalog,
            modifierDisplay: .text
        )
        let document = try XCTUnwrap(canvas.document, "the keymap was read: \(canvas.state)")
        XCTAssertEqual(document.behaviours.count, 3)
        let base = try XCTUnwrap(document.layer(id: 0))
        XCTAssertEqual(document.label(forKey: 0, in: base).primary, "Q", "behaviour 0 answered")
        XCTAssertEqual(document.label(forKey: 10, in: base).secondary, "MT LGUI", "behaviour 7 answered")
        XCTAssertEqual(document.label(forKey: 30, in: base).primary, "#6", "behaviour 6 was refused, so it stays raw")
    }

    /// The rule is scoped to its evidence, and these are the two cases it must not touch:
    /// a keyboard that describes every behaviour gets no failure, and a keyboard with no
    /// behaviour list at all fails on the **list**, in the list's own words, exactly as it
    /// did before. Neither is the lock's signature.
    func testASuppliedCatalogueAndARefusedListAreUnaffectedByTheAllRefusedRule() async throws {
        // Someone else's keyboard: stock ZMK Studio, upstream behaviours, a name that is
        // not the Temper's. Every description answers, so nothing about it is a failure.
        let stock = await connect(persona: .otherKeyboard)
        XCTAssertEqual(stock.session.phase, .connected)
        XCTAssertNil(stock.session.behaviourCatalogFailure, "a fully described catalogue is a success")
        XCTAssertEqual(stock.session.behaviourCatalog?.metadata.count, 15)
        XCTAssertEqual(stock.session.behaviourGeneration, 1)

        // A keyboard with no behaviours subsystem at all: the list is refused, which is the
        // `.rpcNotFound` path this client has always had. Nothing was listed, so the
        // all-refused rule never sees it.
        let refusing = await connect(persona: .otherKeyboard) { transport in
            InterceptingTransport(wrapping: transport) { request in
                guard case .behaviors(let behaviors) = request.subsystem,
                      case .listAllBehaviors? = behaviors.requestType
                else { return nil }
                return StudioReply.error(.rpcNotFound, requestID: request.requestID)
            }
        }
        XCTAssertEqual(refusing.session.behaviourCatalogFailure, .rpcNotFound)
        XCTAssertEqual(
            refusing.session.behaviourCatalogFailure?.userFacing(.behaviourList),
            "This keyboard does not implement the behaviour list, so its keycaps keep raw ids."
        )
        XCTAssertNil(refusing.session.behaviourCatalog)
    }

    // MARK: - The read that outlives the session that started it

    /// A catalogue read that lands **after** its session ended is not published.
    ///
    /// The read is the handshake's last step and by far its longest — one list plus one
    /// `get_behavior_details` per behaviour — so it is the one step a person can walk out
    /// on: leaving Demo Mode while it runs, or a keyboard whose link dies mid-read.
    /// `tearDownLink()` has already cleared the catalogue and the failure by then, and
    /// nothing else would ever clear them again, so a completion that wrote its answer
    /// back would publish a catalogue for a keyboard that is no longer there and move
    /// `behaviourGeneration` on a session that is over.
    ///
    /// The order is constructed rather than hoped for: the read's first write is parked at
    /// the transport, the session is left, and only then is the write let through. `leave()`
    /// runs to completion on the main actor before the parked write can resume, so the
    /// completion is guaranteed to see a session that has ended.
    func testACatalogueThatLandsAfterItsSessionEndedIsNotPublished() async {
        let device = SyntheticDeviceSession(persona: .temper)
        let gate = HoldingTransport(wrapping: device.clientTransport, holding: { $0.isListAllBehaviors })

        let driver = FakeBLEDriver()
        driver.connectResult = .success(gate)
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        let session = EditorSession(
            discovery: discovery,
            lockResyncClock: ManualDeadlineScheduler(),
            lockResyncInterval: .seconds(1)
        )

        let id = UUID()
        discovery.startScan()
        driver.advertise(.studioKeyboard(id: id))
        await expectEventually("RanTemper to be listed") { discovery.keyboards.count == 1 }

        // `connectBLE` does not return until the handshake's last read does, so the attempt
        // runs on its own task: the session is live — and drawing the canvas — before the
        // catalogue read starts, which is exactly the window this is about.
        let connecting = Task {
            await session.connectBLE(BLEKeyboard(id: id, name: "RanTemper", signalStrength: -50))
        }
        await expectEventually("the session to be live with its catalogue read parked") {
            session.phase == .connected && gate.heldCount == 1
        }

        // The user leaves, or the link goes; either way the session tears itself down while
        // the read is still in flight.
        session.leave()
        XCTAssertEqual(session.phase, .disconnected)

        // The parked write is let through, the keyboard answers, and the read completes — for
        // nobody.
        gate.release()
        await connecting.value

        XCTAssertNil(session.behaviourCatalog, "nothing describes a keyboard that is no longer there")
        XCTAssertNil(
            session.behaviourCatalogFailure,
            "a read that outlived its session has no failure this session can report"
        )
        XCTAssertEqual(session.behaviourGeneration, 0, "no read landed, so nothing moved")
    }

    // MARK: - 3. The race: a catalogue that lands during a route's first load

    /// A client whose `keymap.get_keymap` write is parked until the test opens the gate,
    /// with the handshake already run so the rest of the conversation is real.
    private struct GatedFixture {
        let device: SyntheticDeviceSession
        let gate: HoldingTransport
        let client: StudioClient
    }

    private func gatedFixture() async throws -> GatedFixture {
        let device = SyntheticDeviceSession(persona: .temper)
        let gate = HoldingTransport(wrapping: device.clientTransport, holding: { $0.isGetKeymap })
        let client = StudioClient(transport: gate, deadlines: SystemDeadlineScheduler())
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()
        return GatedFixture(device: device, gate: gate, client: client)
    }

    /// The canvas's load starts at the same moment as the handshake's read, so the
    /// catalogue can arrive **while `KeymapModel.load` is awaiting the keymap**. This is
    /// that order, constructed: the keymap write is held, the catalogue is applied, the
    /// keymap is released. The document the load then builds must be described by the
    /// catalogue the model was handed, not by the `nil` it captured at task start.
    func testACatalogueThatLandsWhileTheCanvasAwaitsTheKeymapSurvives() async throws {
        let fixture = try await gatedFixture()
        let catalog = try await fixture.client.sessionBehaviourCatalog()
        let model = KeymapModel()

        let load = Task {
            await model.load(using: fixture.client, profile: nil, behaviours: nil, modifierDisplay: .text)
        }
        await expectEventually("the canvas's get_keymap to be held open") {
            fixture.gate.heldCount == 1
        }

        // The session's read lands now — mid-load, with no document to name.
        model.applyBehaviours(catalog)
        XCTAssertEqual(
            model.catalog?.metadata.count, 15,
            "the model keeps the catalogue it was handed, document or no document"
        )
        XCTAssertNil(model.document, "which is the whole race: the keymap has not arrived yet")

        fixture.gate.release()
        await load.value

        guard case .ready(let document) = model.state else {
            return XCTFail("expected a ready canvas, got \(model.state)")
        }
        XCTAssertEqual(
            document.behaviours.count, 15,
            "the load applied the catalogue it remembered, not the nil it was handed"
        )
        let base = try XCTUnwrap(document.layer(id: 0))
        XCTAssertEqual(document.label(forKey: 0, in: base).primary, "Q")
        XCTAssertEqual(
            document.label(forKey: 10, in: base).secondary,
            "MT LGUI",
            "a dropped catalogue would have left #id labels and an empty picker for the session"
        )
    }

    /// The same interleaving on the Combos route, which had the same flaw and the same
    /// fix: the document it builds is described by the remembered catalogue, so the
    /// rows' plain-English bindings are the keyboard's words rather than `Behaviour #0`.
    func testACatalogueThatLandsWhileTheCombosRouteAwaitsTheKeymapSurvives() async throws {
        let fixture = try await gatedFixture()
        _ = try await fixture.client.setCombo(
            index: 0,
            combo: ComboValue(
                keyPositions: [0, 1],
                binding: TemperBinding.kp(.a).proto.asValue,
                layers: 0,
                timeoutMs: 50,
                requirePriorIdleMs: 0,
                slowRelease: false
            ).proto
        )
        let catalog = try await fixture.client.sessionBehaviourCatalog()
        let model = CombosModel()

        let load = Task { await model.load(using: fixture.client, behaviours: nil) }
        await expectEventually("the combos route's get_keymap to be held open") {
            fixture.gate.heldCount == 1
        }

        model.applyBehaviours(catalog)
        XCTAssertEqual(model.catalog?.metadata.count, 15)
        XCTAssertNil(model.document, "the route has read no keymap yet")

        fixture.gate.release()
        await load.value

        XCTAssertEqual(model.state, .ready, "the pool loaded")
        XCTAssertEqual(model.rows.map(\.index), [0])
        XCTAssertEqual(
            model.rows.first?.binding,
            "A",
            "the row is named from the catalogue that arrived mid-load, not from its raw id"
        )
        XCTAssertEqual(model.document?.behaviours.count, 15)
    }
}
