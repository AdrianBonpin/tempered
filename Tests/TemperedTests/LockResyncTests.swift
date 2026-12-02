import SwiftProtobuf
import XCTest
@testable import Tempered

/// A live session noticing an unlock the keyboard never announced.
///
/// This is the defect the owner's keyboard found and no fixture could (ticket 17
/// follow-up 1): pressing `&studio_unlock` changed the keyboard, a fresh handshake
/// straight afterwards reported `Unlocked`, and the live session stayed on the
/// non-dismissable modal for 240 seconds with the deferred Capability Probes still
/// waiting. Nothing was wrong with the connect sequence — `applyLockState` simply
/// only ever ran off `client.lockStateUpdates()`, and no fixture could show the gap
/// because every persona announced its lock changes.
///
/// The device side of these tests is `SyntheticDevicePersona.silentLockTemper`: the
/// faithful locked Temper that changes its lock state and emits nothing. It models
/// the *observation* rather than a cause — whether the firmware failed to emit
/// `lock_state_changed` or the link dropped it is unknowable from the client, and
/// the fix has to be right under both, which is why the poll asks rather than
/// listening harder.
///
/// The time side is `ManualDeadlineScheduler`, the same fake the client's timeouts
/// use: the session arms its interval on an injected `DeadlineScheduling`, so a
/// test fires one interval by hand and no test sleeps for a real second.
@MainActor
final class LockResyncTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A session connected over the BLE seam to a Synthetic Device, with the
    /// re-read's clock in the test's hand and a frame counter on the link.
    private struct Fixture {
        let session: EditorSession
        let device: SyntheticDeviceSession
        let counting: CountingTransport
        let clock: ManualDeadlineScheduler
        let keyboard: BLEKeyboard
    }

    private func makeFixture(
        persona: SyntheticDevicePersona,
        interval: Duration = .seconds(1)
    ) async -> Fixture {
        let device = SyntheticDeviceSession(persona: persona)
        let counting = CountingTransport(wrapping: device.clientTransport)
        let driver = FakeBLEDriver()
        driver.connectResult = .success(counting)

        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        let clock = ManualDeadlineScheduler()
        let session = EditorSession(
            discovery: discovery,
            lockResyncClock: clock,
            lockResyncInterval: interval
        )

        let id = UUID()
        discovery.startScan()
        driver.advertise(.studioKeyboard(id: id, name: "RanTemper"))
        await expectEventually("RanTemper to be listed") { discovery.keyboards.count == 1 }

        let keyboard = BLEKeyboard(id: id, name: "RanTemper", signalStrength: -50)
        await session.connectBLE(keyboard)

        return Fixture(session: session, device: device, counting: counting, clock: clock, keyboard: keyboard)
    }

    /// How many `core.get_lock_state` requests reached the device — the read the
    /// poll exists to make, counted at the device rather than inferred from the
    /// session's own state.
    private func lockReads(_ fixture: Fixture) async -> Int {
        let log = await fixture.device.device.requestLog
        return log.filter { request in
            switch request.subsystem {
            case .core(let core)?:
                if case .getLockState? = core.requestType { return true }
                return false
            default:
                return false
            }
        }.count
    }

    // MARK: - The hardware case: unlocked, announced to nobody

    func testALockedSessionNoticesAnUnannouncedUnlockByAskingAgain() async {
        let fixture = await makeFixture(persona: .silentLockTemper)

        // A faithful locked Temper: the fork probes were deferred, so the session
        // sits on the non-dismissable modal with Combos and Behaviours "Not
        // confirmed".
        XCTAssertEqual(fixture.session.lockState, .locked)
        XCTAssertTrue(fixture.session.isLocked)
        XCTAssertTrue(fixture.session.capabilities.awaitsUnlock)
        XCTAssertEqual(
            fixture.session.availability.enabledRoutes,
            [.keymap, .keyboardTest],
            "the fork-only routes await the unlock; the Keyboard Test needs no probe"
        )

        // And, being locked, it is polling — on the injected interval, so this is
        // provable without waiting for it.
        XCTAssertEqual(fixture.clock.armedTimeouts, [.seconds(1)])

        // The owner presses `&studio_unlock` on the keyboard. This device changes
        // its lock state and announces nothing, which is what the real keyboard
        // did. Nothing arrives, so nothing moves.
        await fixture.device.simulateUnlockGesture()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(fixture.session.lockState, .locked, "unannounced, so the session still believes it is locked")
        XCTAssertTrue(fixture.session.isLocked, "the modal's binding is `isLocked`: it is still up")

        // One interval later the session asks, and the answer settles everything
        // through the same path an announcement takes.
        await fixture.clock.fireAll()

        XCTAssertEqual(fixture.session.lockState, .unlocked, "the answer came from the keyboard, not from silence")
        XCTAssertFalse(fixture.session.isLocked, "the modal closes itself")

        await expectEventually("the deferred probes to settle after the re-read") {
            fixture.session.capabilities.combos == .supported
        }
        XCTAssertEqual(fixture.session.capabilities.customBehaviors, .supported)
        XCTAssertFalse(fixture.session.capabilities.awaitsUnlock)
        XCTAssertEqual(
            fixture.session.availability.enabledRoutes,
            ExpectedRoutes.forkOverBluetooth,
            "Combos and Behaviours open without a reconnect"
        )
        XCTAssertEqual(fixture.session.phase, .connected, "noticing the unlock does not disturb the session")
        XCTAssertTrue(fixture.clock.armedTimeouts.isEmpty, "an unlocked session is not polled")
    }

    // MARK: - The fast path is still the fast path

    func testTheAnnouncementStillFlipsTheLockImmediatelyWithoutAnyRead() async {
        let fixture = await makeFixture(persona: .faithfulLockedTemper)
        XCTAssertTrue(fixture.session.isLocked)
        let readsAtConnect = await lockReads(fixture)
        XCTAssertEqual(readsAtConnect, 1, "the handshake's own core.get_lock_state")

        // This device announces, so the notification closes the modal — no
        // interval has to elapse, and the test fires none.
        await fixture.device.simulateUnlockGesture()

        await expectEventually("the announcement to be applied") { !fixture.session.isLocked }
        XCTAssertEqual(fixture.session.lockState, .unlocked)
        await expectEventually("the deferred probes to settle from the announcement") {
            fixture.session.capabilities.combos == .supported
        }
        XCTAssertEqual(fixture.session.availability.enabledRoutes, ExpectedRoutes.forkOverBluetooth)
        XCTAssertTrue(fixture.clock.armedTimeouts.isEmpty, "the announcement disarmed the poll")

        let readsAfterUnlock = await lockReads(fixture)
        XCTAssertEqual(
            readsAfterUnlock,
            readsAtConnect,
            "the notification answered it: the fast path needed no re-read"
        )
    }

    // MARK: - A still-locked answer keeps everything where it was

    func testAReReadThatReportsStillLockedKeepsTheModalUpAndTheProbesDeferred() async {
        let fixture = await makeFixture(persona: .silentLockTemper)
        let readsAtConnect = await lockReads(fixture)

        await fixture.clock.fireAll()

        XCTAssertEqual(fixture.session.lockState, .locked, "a still-locked answer is not a state change")
        XCTAssertTrue(fixture.session.isLocked)
        XCTAssertEqual(fixture.session.capabilities.combos, .unprobed, "nothing is inferred from asking again")
        XCTAssertTrue(fixture.session.capabilities.awaitsUnlock)
        XCTAssertEqual(
            fixture.session.availability.enabledRoutes,
            [.keymap, .keyboardTest],
            "the fork-only routes await the unlock; the Keyboard Test needs no probe"
        )

        var reads = await lockReads(fixture)
        XCTAssertEqual(reads, readsAtConnect + 1, "one interval is one core.get_lock_state")
        XCTAssertEqual(fixture.clock.armedTimeouts, [.seconds(1)], "still locked, so the next re-read is armed")

        // Twice, because a poll that runs exactly once would pass the assertions
        // above and still leave a user stuck on the second interval.
        await fixture.clock.fireAll()

        XCTAssertTrue(fixture.session.isLocked)
        XCTAssertTrue(fixture.session.capabilities.awaitsUnlock)
        reads = await lockReads(fixture)
        XCTAssertEqual(reads, readsAtConnect + 2)
        XCTAssertEqual(fixture.clock.armedTimeouts, [.seconds(1)])
    }

    // MARK: - The poll stops when it has nothing left to learn

    func testNoFrameGoesOnTheWireOnceTheKeyboardIsUnlocked() async {
        let fixture = await makeFixture(persona: .silentLockTemper)
        await fixture.device.simulateUnlockGesture()
        await fixture.clock.fireAll()
        XCTAssertFalse(fixture.session.isLocked)

        // The unlock settles in two rounds, and the poll stops after both: the deferred
        // probes, then the behaviour metadata the lock refused at connect (one list, one
        // description per behaviour). Waiting for the second read too, because "the
        // session has finished with the unlock" is what this test is about — the counter
        // below must not catch the tail of a round that was still in flight.
        await expectEventually("the deferred probes to settle") {
            fixture.session.capabilities.combos == .supported
        }
        await expectEventually("the catalogue the lock refused to be re-read") {
            fixture.session.behaviourCatalog != nil
        }
        let readsAfterUnlock = await lockReads(fixture)
        XCTAssertEqual(fixture.clock.armedCount, 0, "nothing is armed on an unlocked session")

        fixture.counting.reset()
        await fixture.clock.fireAll()
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(fixture.counting.writeCount, 0, "an unlocked session costs no radio traffic")
        let readsAfterFiring = await lockReads(fixture)
        XCTAssertEqual(readsAfterFiring, readsAfterUnlock, "and asks no further questions")
    }

    func testNothingPollsWhileTheSessionIsUnlocked() async {
        // The Temper as Demo Mode runs it, unlocked from the first reply.
        let fixture = await makeFixture(persona: .temper)
        XCTAssertFalse(fixture.session.isLocked)
        XCTAssertEqual(fixture.clock.armedCount, 0, "an unlocked session has nothing to re-read")

        let readsAtConnect = await lockReads(fixture)
        XCTAssertEqual(readsAtConnect, 1, "the handshake asked once and never needs to again")

        fixture.counting.reset()
        await fixture.clock.fireAll()
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(fixture.counting.writeCount, 0)
        let readsAfterFiring = await lockReads(fixture)
        XCTAssertEqual(readsAfterFiring, readsAtConnect)
    }

    func testTheReReadIntervalIsTheSessionsToConfigure() async {
        // The interval is injected rather than baked in, which is what lets every
        // other test here run without waiting a real second — and what a radio
        // budget can be tuned against later without touching the mechanism.
        let fixture = await makeFixture(persona: .silentLockTemper, interval: .milliseconds(250))
        XCTAssertEqual(fixture.clock.armedTimeouts, [.milliseconds(250)])
    }

    // MARK: - The poll stops when the session does

    func testThePollStopsWhenTheLinkDies() async {
        let fixture = await makeFixture(persona: .silentLockTemper)
        XCTAssertEqual(fixture.clock.armedTimeouts, [.seconds(1)])

        // The keyboard goes out of range or is switched off.
        fixture.device.disconnect(.linkLost)
        await expectEventually("the session to report the drop") { !fixture.session.isConnected }
        XCTAssertEqual(fixture.clock.armedCount, 0, "a dead link is not asked anything")

        fixture.counting.reset()
        await fixture.clock.fireAll()
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(fixture.counting.writeCount, 0, "nothing is written to a link that is gone")
        XCTAssertNotNil(fixture.session.failureMessage)
    }

    func testLeavingALockedSessionStopsThePoll() async {
        let fixture = await makeFixture(persona: .silentLockTemper)
        XCTAssertEqual(fixture.clock.armedCount, 1)

        fixture.session.leave()

        XCTAssertNil(fixture.session.lockState, "the session holds nothing that pretends to be live")
        XCTAssertEqual(fixture.clock.armedCount, 0, "leaving a session takes its poll with it")

        fixture.counting.reset()
        await fixture.clock.fireAll()
        XCTAssertEqual(fixture.counting.writeCount, 0)
    }

    // MARK: - One routine, so a demo and a keyboard cannot disagree

    func testTheDemoGestureDiscoversTheUnlockThroughTheSameRoutineAsThePoll() async {
        let clock = ManualDeadlineScheduler()
        let session = EditorSession(lockResyncClock: clock, lockResyncInterval: .seconds(1))

        // A demo device that, like the real keyboard, unlocks without saying so —
        // and no interval is ever fired here: the gesture's own re-read is what
        // has to notice, through the routine the poll calls.
        await session.startDemo(
            DemoDeviceOption(
                id: "silent-temper",
                title: "Temper, silently unlocking",
                detail: "The Temper with its lock engaged, changing state without announcing it.",
                persona: .silentLockTemper
            )
        )

        XCTAssertTrue(session.isLocked)
        XCTAssertEqual(clock.armedTimeouts, [.seconds(1)], "a locked demo is polled like a locked keyboard")

        await session.runSyntheticUnlock()

        XCTAssertEqual(session.lockState, .unlocked)
        XCTAssertFalse(session.isLocked, "the modal closes from the re-read, not from a notification")
        await expectEventually("the deferred probes to settle") {
            session.capabilities.combos == .supported
        }
        XCTAssertEqual(session.availability.enabledRoutes, ExpectedRoutes.forkWithoutKeyboardTest)
        XCTAssertTrue(clock.armedTimeouts.isEmpty, "one unlock path, so the poll ends here too")
    }

    // MARK: - The fixture itself

    nonisolated func testTheSilentPersonaChangesItsLockStateAndEmitsNothing() async throws {
        // What makes every other test here meaningful: the device really does move
        // its lock, and really is silent about it.
        let harness = SyntheticDeviceHarness(persona: .silentLockTemper)
        let lockState = try await harness.client.getLockState()
        XCTAssertEqual(lockState, .locked)

        // A short deadline on purpose: "nothing was announced" has to be a
        // bounded observation, not a five-second wait.
        let updates = await DeadlinedStream(
            harness.client.lockStateUpdates(),
            timeout: .milliseconds(50)
        )
        let seeded = await nextElement(from: updates, awaited: "the seeded lock state")
        XCTAssertEqual(seeded, .locked)

        await harness.session.simulateUnlockGesture()

        // No announcement arrived — asserted before anything reads the state, since
        // a read is itself published on this stream (which is the client doing its
        // job, not the device announcing).
        let announcement = await updates.next()
        XCTAssertEqual(announcement, .timedOut(.milliseconds(50)), "no announcement was emitted")

        let now = try await harness.client.getLockState()
        XCTAssertEqual(now, .unlocked, "the keyboard is unlocked: a read says so")
    }

    nonisolated func testAnAnnouncingPersonaStillEmitsTheChange() async throws {
        // The other half of the fixture field: `.announces` is the default, and a
        // persona that does not opt out keeps behaving exactly as before.
        let harness = SyntheticDeviceHarness(persona: .faithfulLockedTemper)
        _ = try await harness.client.getLockState()

        let updates = await harness.lockStateUpdates()
        _ = await nextElement(from: updates, awaited: "the seeded lock state")

        await harness.session.simulateUnlockGesture()

        let announced = await nextElement(from: updates, awaited: "the unlock announcement")
        XCTAssertEqual(announced, .unlocked)
        let undelivered = await harness.session.device.undeliveredResponses
        XCTAssertEqual(undelivered, 0, "the announcement reached the wire; nothing was buffered or lost")
    }
}
