import SwiftProtobuf
import XCTest
@testable import Tempered

/// Proves the client against a **faithful** locked keyboard: a Temper whose lock
/// gate is the firmware's own, so a locked session refuses every
/// `ZMK_STUDIO_RPC_HANDLER_SECURED` tag — the whole keymap and combos surface,
/// reads included — and answers exactly three unsecured ones.
///
/// This is the defect the fixture's old "writes are gated, reads always answer"
/// model hid. On real firmware (`app/src/studio/rpc.c` at the revision
/// `config/west.yml` pins) the lock check runs before the handler, so
/// `combos.get_combos` and `behaviors.get_custom_behaviors` — the two Capability
/// Probes — answer `UNLOCK_REQUIRED` on a locked keyboard, which is neither
/// "unsupported" nor a transient failure. A client that propagated that error
/// could not connect to a freshly booted Temper at all, and one that loaded the
/// keymap before unlocking could not read a single binding.
///
/// The device side of these tests is `SyntheticDevicePersona.faithfulLockedTemper`
/// (`lockGate: .securedHandlers`); the client side is the rule "`RPC_NOT_FOUND` ⇒
/// unsupported; `UNLOCK_REQUIRED` ⇒ unprobed, re-probe after unlock; anything
/// else ⇒ propagate".
final class LockedKeyboardSecuredRPCTests: XCTestCase {
    // MARK: - The three unsecured tags still answer

    func testALockedFaithfulTemperAnswersOnlyTheUnsecuredTags() async throws {
        let harness = SyntheticDeviceHarness(persona: .faithfulLockedTemper)

        // `core.get_device_info` — unsecured.
        let info = try await harness.client.getDeviceInfo()
        XCTAssertEqual(info.name, "RanTemper", "device info answers while locked; it is unsecured")

        // `core.get_lock_state` — unsecured, and it is how a session learns it has
        // to unlock before it can read anything else.
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)

        // `behaviors.list_all_behaviors` — the only unsecured behaviours tag, and
        // the reason the Behaviour Picker can be populated on a locked keyboard.
        let ids = try await harness.client.listAllBehaviors()
        XCTAssertEqual(ids, TemperProfile.behaviours.map(\.localID))
    }

    // MARK: - The probe defers instead of aborting the connection

    func testConnectingToALockedFaithfulTemperDefersTheProbeInsteadOfThrowing() async throws {
        let harness = SyntheticDeviceHarness(persona: .faithfulLockedTemper)

        // The handshake a real connect runs. Before this branch existed, the probe
        // inside it threw `unlockRequired` and the app failed to connect at all.
        let info = try await harness.client.getDeviceInfo()
        XCTAssertEqual(info.name, "RanTemper")
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)

        let probed = try await harness.client.probeCapabilities()
        XCTAssertEqual(probed.combos, .unprobed, "a locked keyboard proved nothing about combos")
        XCTAssertEqual(probed.customBehaviors, .unprobed)
        XCTAssertFalse(
            probed.supports(.combos),
            "unprobed is not supported: absent evidence is not consent"
        )
        XCTAssertTrue(probed.awaitsUnlock, "the probe was deferred, not settled")
        XCTAssertEqual(
            probed.deferredUntilUnlock,
            [.combos, .customBehaviors],
            "both fork-only probes are secured, so both wait for the unlock"
        )

        // And the round is recorded, so a route reading capabilities later sees
        // the same deferral rather than silence.
        let remembered = await harness.client.probedCapabilities()
        XCTAssertEqual(remembered, probed)
    }

    // MARK: - Reads are refused, and the refusal is not swallowed

    func testLoadingTheKeymapWhileLockedThrowsUnlockRequired() async throws {
        let harness = SyntheticDeviceHarness(persona: .faithfulLockedTemper)
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)

        do {
            _ = try await harness.client.getKeymap()
            XCTFail("a locked Temper refuses keymap.get_keymap: it is a secured handler")
        } catch {
            XCTAssertEqual(
                error as? StudioError,
                .unlockRequired,
                "the keyboard's own refusal reaches the caller as the typed error"
            )
        }

        do {
            _ = try await harness.client.getPhysicalLayouts()
            XCTFail("a locked Temper refuses keymap.get_physical_layouts too")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }

        // A refusal is a refusal: the keyboard still holds the keymap it always
        // held, and nothing was written to find out.
        let keymap = await harness.session.device.keymap
        XCTAssertEqual(keymap.layers.map(\.name), ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"])
        let log = await harness.session.device.requestLog
        XCTAssertFalse(log.contains { SyntheticDeviceState.isWrite($0) }, "a read refusal is not an edit")
    }

    // MARK: - Unlock, then load

    func testAfterTheUnlockGestureTheDeferredProbesResolveAndTheKeymapLoads() async throws {
        let harness = SyntheticDeviceHarness(persona: .faithfulLockedTemper)
        let info = try await harness.client.getDeviceInfo()
        XCTAssertEqual(info.name, "RanTemper")
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)

        // Probing first — the wrong order on real hardware — costs nothing but a
        // deferral.
        let deferred = try await harness.client.probeCapabilities()
        XCTAssertTrue(deferred.awaitsUnlock)

        // Subscribe before the gesture: the client seeds a late subscriber with
        // the state it knows and buffers everything after it.
        let updates = await harness.lockStateUpdates()
        let seeded = await nextElement(from: updates, awaited: "the seeded lock state")
        XCTAssertEqual(seeded, .locked)

        await harness.session.simulateUnlockGesture()
        let announced = await nextElement(from: updates, awaited: "the unlock announcement")
        XCTAssertEqual(announced, .unlocked)

        // The connect sequence's second half: settle what the lock deferred.
        let settled = try await harness.client.probeDeferredCapabilities()
        XCTAssertEqual(settled.combos, .supported)
        XCTAssertEqual(settled.customBehaviors, .supported)
        XCTAssertFalse(settled.awaitsUnlock, "nothing is waiting once the probes have answered")
        XCTAssertTrue(settled.supports(.combos))

        // And the editor can load, which was impossible before the unlock.
        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers.count, 7)
        XCTAssertEqual(keymap.availableLayers, 4)
        XCTAssertEqual(keymap.layers[0].bindings[0], TemperBinding.kp(.q).proto)
        let layouts = try await harness.client.getPhysicalLayouts()
        XCTAssertEqual(layouts.layouts, [TemperLayout.physicalLayout])
    }

    func testSettlingDeferredProbesAsksForNothingWhenNothingWasDeferred() async throws {
        let harness = SyntheticDeviceHarness(persona: .temper)
        try await harness.connect()

        let before = await harness.session.device.requestLog.count
        let settled = try await harness.client.probeDeferredCapabilities()
        XCTAssertEqual(settled.combos, .supported)
        XCTAssertEqual(settled.customBehaviors, .supported)
        let after = await harness.session.device.requestLog.count
        XCTAssertEqual(after, before, "a settled capability is not asked again: the deferred set is empty")
    }

    // MARK: - The device's own gate, asked directly

    func testTheDeviceRefusesASecuredReadAndAnswersAnUnsecuredOne() async throws {
        // The client's local refusal must not be what answers these: the device is
        // asked directly, the way a hand-written frame would.
        let harness = SyntheticDeviceHarness(persona: .faithfulLockedTemper)

        let secured = Zmk_Studio_Request.with {
            $0.requestID = 7
            $0.keymap = .with { $0.getKeymap = true }
        }
        let refused = await harness.send(secured)
        XCTAssertEqual(
            refused,
            [StudioReply.error(.unlockRequired, requestID: 7)],
            "a secured read answers UNLOCK_REQUIRED before its handler runs"
        )

        let unsecured = Zmk_Studio_Request.with {
            $0.requestID = 8
            $0.behaviors = .with { $0.listAllBehaviors = true }
        }
        let answers = await harness.send(unsecured)
        XCTAssertEqual(
            answers.first?.requestResponse.requestID,
            8,
            "list_all_behaviors answers while locked, which is why the picker can be filled"
        )
        XCTAssertEqual(
            answers.first?.requestResponse.behaviors.listAllBehaviors.behaviors,
            TemperProfile.behaviours.map(\.localID)
        )

        // A request naming no tag at all has no handler entry to hold a flag, so it
        // is not secured: it answers RPC_NOT_FOUND whatever the lock says.
        let unknown = Zmk_Studio_Request.with { $0.requestID = 9 }
        let unknownAnswer = await harness.send(unknown)
        XCTAssertEqual(
            unknownAnswer,
            [StudioReply.error(.rpcNotFound, requestID: 9)],
            "a request naming nothing this keyboard serves is 'not here', not 'not now'"
        )
    }

    func testTheSecuredGateAlsoPreEmptsRPCNotFoundForAStockKeyboard() async throws {
        // The firmware checks the lock before dispatch, so a secured tag that does
        // not exist answers UNLOCK_REQUIRED, not RPC_NOT_FOUND. A client must
        // therefore never read "locked" as "unsupported" — and never read
        // "unsupported" from a refusal it got while locked.
        let harness = SyntheticDeviceHarness(
            persona: SyntheticDevicePersona(
                firmware: .stockUpstream,
                initialLockState: .locked,
                lockGate: .securedHandlers
            )
        )

        let gotCombos = Zmk_Studio_Request.with {
            $0.requestID = 11
            $0.combos = .with { $0.getCombos = true }
        }
        let refused = await harness.send(gotCombos)
        XCTAssertEqual(
            refused,
            [StudioReply.error(.unlockRequired, requestID: 11)],
            "a locked stock keyboard refuses a tag it does not have with UNLOCK_REQUIRED first"
        )

        // Unlocked, the same tag answers what an unsupported tag always answers.
        let info = try await harness.client.getDeviceInfo()
        XCTAssertEqual(info.name, "RanTemper")
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)
        await harness.session.simulateUnlockGesture()
        do {
            _ = try await harness.client.request(
                .with { $0.combos = .with { $0.getCombos = true } }
            )
            XCTFail("a stock keyboard has no combos subsystem")
        } catch {
            XCTAssertEqual(error as? StudioError, .rpcNotFound)
        }
    }

    // MARK: - The tag table itself

    func testTheSecuredTagTableIsExactlyTheFirmwares() async throws {
        // The one fact every other test here rests on, pinned tag by tag: which
        // handlers the firmware tags `ZMK_STUDIO_RPC_HANDLER_SECURED`
        // (`app/src/studio/rpc.c`). Exactly three are unsecured.
        let tags: [(String, Zmk_Studio_Request, Bool)] = [
            // core — device info and lock state unsecured, the other two secured.
            ("core.get_device_info", .with { $0.core = .with { $0.getDeviceInfo = true } }, false),
            ("core.get_lock_state", .with { $0.core = .with { $0.getLockState = true } }, false),
            ("core.lock", .with { $0.core = .with { $0.lock = true } }, true),
            ("core.reset_settings", .with { $0.core = .with { $0.resetSettings = true } }, true),
            // keymap — every tag secured, the reads included.
            ("keymap.get_keymap", .with { $0.keymap = .with { $0.getKeymap = true } }, true),
            ("keymap.get_physical_layouts", .with { $0.keymap = .with { $0.getPhysicalLayouts = true } }, true),
            ("keymap.check_unsaved_changes", .with { $0.keymap = .with { $0.checkUnsavedChanges = true } }, true),
            ("keymap.set_layer_binding", .with { $0.keymap = .with { $0.setLayerBinding = .with { _ in } } }, true),
            ("keymap.save_changes", .with { $0.keymap = .with { $0.saveChanges = true } }, true),
            ("keymap.discard_changes", .with { $0.keymap = .with { $0.discardChanges = true } }, true),
            ("keymap.set_active_physical_layout", .with { $0.keymap = .with { $0.setActivePhysicalLayout = 0 } }, true),
            ("keymap.move_layer", .with { $0.keymap = .with { $0.moveLayer = .with { _ in } } }, true),
            ("keymap.add_layer", .with { $0.keymap = .with { $0.addLayer = .with { _ in } } }, true),
            ("keymap.remove_layer", .with { $0.keymap = .with { $0.removeLayer = .with { _ in } } }, true),
            ("keymap.restore_layer", .with { $0.keymap = .with { $0.restoreLayer = .with { _ in } } }, true),
            ("keymap.set_layer_props", .with { $0.keymap = .with { $0.setLayerProps = .with { _ in } } }, true),
            // behaviors — list_all_behaviors is the only unsecured one.
            ("behaviors.list_all_behaviors", .with { $0.behaviors = .with { $0.listAllBehaviors = true } }, false),
            ("behaviors.get_behavior_details", .with { $0.behaviors = .with { $0.getBehaviorDetails = .with { _ in } } }, true),
            ("behaviors.get_custom_behaviors", .with { $0.behaviors = .with { $0.getCustomBehaviors = true } }, true),
            ("behaviors.set_custom_behavior", .with { $0.behaviors = .with { $0.setCustomBehavior = .with { _ in } } }, true),
            ("behaviors.add_custom_behavior", .with { $0.behaviors = .with { $0.addCustomBehavior = .with { _ in } } }, true),
            ("behaviors.remove_custom_behavior", .with { $0.behaviors = .with { $0.removeCustomBehavior = .with { _ in } } }, true),
            ("behaviors.check_unsaved_changes", .with { $0.behaviors = .with { $0.checkUnsavedChanges = true } }, true),
            ("behaviors.save_changes", .with { $0.behaviors = .with { $0.saveChanges = true } }, true),
            ("behaviors.discard_changes", .with { $0.behaviors = .with { $0.discardChanges = true } }, true),
            // combos — the whole fork subsystem is secured.
            ("combos.get_combos", .with { $0.combos = .with { $0.getCombos = true } }, true),
            ("combos.set_combo", .with { $0.combos = .with { $0.setCombo = .with { _ in } } }, true),
            ("combos.add_combo", .with { $0.combos = .with { $0.addCombo = .with { _ in } } }, true),
            ("combos.remove_combo", .with { $0.combos = .with { $0.removeCombo = .with { _ in } } }, true),
            ("combos.check_unsaved_changes", .with { $0.combos = .with { $0.checkUnsavedChanges = true } }, true),
            ("combos.save_changes", .with { $0.combos = .with { $0.saveChanges = true } }, true),
            ("combos.discard_changes", .with { $0.combos = .with { $0.discardChanges = true } }, true),
            // A request naming no tag has no handler entry to hold a flag.
            ("no subsystem", Zmk_Studio_Request(), false),
        ]

        let unsecured = tags.filter { !SyntheticDeviceState.isSecured($0.1) }.map(\.0)
        XCTAssertEqual(
            unsecured,
            ["core.get_device_info", "core.get_lock_state", "behaviors.list_all_behaviors", "no subsystem"],
            "exactly three real tags are unsecured, plus whatever names no tag at all"
        )

        for (name, request, secured) in tags {
            XCTAssertEqual(SyntheticDeviceState.isSecured(request), secured, "\(name) is secured: \(secured)")
        }
    }

    func testTheWriteGateAndTheSecuredGateAreDifferentQuestions() async throws {
        // The two gates must stay separately testable: the client's local write
        // gate answers "may this frame be written at all", and the firmware's
        // secured gate answers "will a locked keyboard answer it". A keymap read
        // passes one and fails the other, which is exactly the gap that made
        // "probe now, unlock later" look possible.
        let keymapRead = Zmk_Studio_Request.with { $0.keymap = .with { $0.getKeymap = true } }
        XCTAssertFalse(SyntheticDeviceState.isWrite(keymapRead), "the client lets a read through while locked")
        XCTAssertTrue(SyntheticDeviceState.isSecured(keymapRead), "the keyboard does not")

        let deviceInfo = Zmk_Studio_Request.with { $0.core = .with { $0.getDeviceInfo = true } }
        XCTAssertFalse(SyntheticDeviceState.isWrite(deviceInfo))
        XCTAssertFalse(SyntheticDeviceState.isSecured(deviceInfo), "device info is the one read both allow")

        let write = Zmk_Studio_Request.with { $0.keymap = .with { $0.setLayerBinding = .with { _ in } } }
        XCTAssertTrue(SyntheticDeviceState.isWrite(write))
        XCTAssertTrue(SyntheticDeviceState.isSecured(write), "every write is secured as well")
    }

    // MARK: - The two gates are separate dimensions

    func testTheSecuredGateAndTheForkSurfaceAreIndependent() async throws {
        // The fork surface present, and locked: the fork half still decides
        // RPC_NOT_FOUND-after-unlock, the gate decides UNLOCK_REQUIRED-while-locked.
        let lockedFork = SyntheticDeviceHarness(persona: .faithfulLockedTemper)
        let lockedState = try await lockedFork.client.getLockState()
        XCTAssertEqual(lockedState, .locked)
        do {
            _ = try await lockedFork.getCombos()
            XCTFail("get_combos is secured, so a locked keyboard refuses it")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }

        // The same device unlocked answers, and answers the fork's own pools.
        let updates = await lockedFork.lockStateUpdates()
        _ = await nextElement(from: updates, awaited: "the seeded lock state")
        await lockedFork.session.simulateUnlockGesture()
        _ = await nextElement(from: updates, awaited: "the unlock announcement")
        let combos = try await lockedFork.getCombos()
        XCTAssertEqual(combos.maxCombos, TemperForkPool.comboCapacity)
        let pool = try await lockedFork.getCustomBehaviors()
        XCTAssertEqual(pool.max, TemperForkPool.customBehaviourCapacity)

        // Unlocked, the faithful gate is invisible: the same device on the wire as
        // `.temper`.
        let unlockedFork = SyntheticDeviceHarness(persona: .faithfulTemper)
        let probed = try await unlockedFork.client.probeCapabilities()
        XCTAssertEqual(probed.combos, .supported)
        XCTAssertEqual(probed.customBehaviors, .supported)
        XCTAssertFalse(probed.awaitsUnlock)

        // And `.temper` itself is untouched: Demo Mode still starts editable.
        let demo = SyntheticDeviceHarness(persona: .temper)
        let demoState = try await demo.client.getLockState()
        XCTAssertEqual(demoState, .unlocked)
        let demoProbed = try await demo.client.probeCapabilities()
        XCTAssertEqual(demoProbed.combos, .supported)
        XCTAssertEqual(demoProbed.customBehaviors, .supported)
    }

    // MARK: - The old, non-faithful gate still means what it meant

    func testTheWritesOnlyGateStillAnswersReadsWhileLocked() async throws {
        // Ticket 07's simplification is a legal scripted peer and its tests pin
        // it: `.lockedTemper` answers secured reads and refuses writes.
        let harness = SyntheticDeviceHarness(persona: .lockedTemper)
        try await harness.connect()

        let keymap = try await harness.client.getKeymap()
        XCTAssertEqual(keymap.layers.count, 7)
        let combos = try await harness.getCombos()
        XCTAssertEqual(combos.maxCombos, TemperForkPool.comboCapacity)
        let probed = await harness.client.probedCapabilities()
        XCTAssertEqual(probed?.combos, .supported, "the writes-only gate never deferred a probe")
        XCTAssertEqual(probed?.awaitsUnlock, false)
    }
}
