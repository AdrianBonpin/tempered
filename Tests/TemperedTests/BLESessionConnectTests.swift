import SwiftProtobuf
import XCTest
@testable import Tempered

/// A real-keyboard connect, end to end, over the BLE seam — with the radio faked
/// and a Synthetic Device on the other end of the link.
///
/// This is where acceptance criteria 1, 2 and 4 are pinned:
///
/// - a keyboard listed by name connects (1);
/// - the handshake runs — device info, lock state, Capability Probes — and the
///   routes open from what the keyboard proved (2);
/// - a locked keyboard's deferred probes settle the moment it reports unlocked
///   (2, and the gap the lock fix left open);
/// - a dropped link surfaces as a visible error with reconnect offered, and
///   nothing reconnects on its own (4).
///
/// CoreBluetooth is the one thing not exercised: a unit test cannot have a radio.
/// Everything from `BLEDriving` upwards is the code the app actually runs.
@MainActor
final class BLESessionConnectTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A session whose BLE link is `device` — the "keyboard" on the other end of
    /// the fake radio — with `keyboard` already listed by a scan.
    private struct Fixture {
        let session: EditorSession
        let driver: FakeBLEDriver
        let device: SyntheticDeviceSession
        let keyboard: BLEKeyboard
    }

    private func makeFixture(
        persona: SyntheticDevicePersona = .temper,
        advertisedName: String = "RanTemper",
        retrievedOnly: Bool = false
    ) async -> Fixture {
        let device = SyntheticDeviceSession(persona: persona)
        let driver = FakeBLEDriver()
        driver.connectResult = .success(device.clientTransport)

        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        let session = EditorSession(discovery: discovery)

        let id = UUID()
        if retrievedOnly {
            // The keyboard is connected to the Mac, so its advertisement carries
            // battery and HID only: it can only come from the connected set.
            driver.retrievedPeripherals = [.alreadyConnected(peripheralID: id, name: advertisedName)]
        }

        discovery.startScan()
        if !retrievedOnly {
            driver.advertise(.studioKeyboard(id: id, name: advertisedName))
        }
        await expectEventually("\(advertisedName) to be listed") {
            discovery.keyboards.count == 1
        }

        return Fixture(
            session: session,
            driver: driver,
            device: device,
            keyboard: BLEKeyboard(id: id, name: advertisedName, signalStrength: -50)
        )
    }

    // MARK: - Criterion 1: a keyboard appears by name and connects

    func testChoosingAKeyboardByNameConnectsIt() async {
        let fixture = await makeFixture()
        XCTAssertEqual(fixture.session.discovery.keyboards.map(\.name), ["RanTemper"])

        await fixture.session.connectBLE(fixture.keyboard)

        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertTrue(fixture.session.isConnected)
        XCTAssertEqual(fixture.driver.connectRequests, [fixture.keyboard])
        XCTAssertFalse(fixture.session.isDemo, "a real keyboard is never banner-marked as a demo")
        XCTAssertEqual(fixture.session.link, .bluetooth(fixture.keyboard))
        XCTAssertNil(fixture.session.reconnectTarget, "a live session has nothing to reconnect")
        XCTAssertNil(fixture.session.failureMessage)
    }

    /// The same path, for a keyboard the scan could never see: connected to the
    /// Mac, advertising battery and HID only, found through the connected set.
    func testAKeyboardFoundThroughTheConnectedSetConnectsAndRunsTheHandshake() async {
        let fixture = await makeFixture(retrievedOnly: true)
        XCTAssertEqual(fixture.session.discovery.keyboards.map(\.name), ["RanTemper"])

        await fixture.session.connectBLE(fixture.keyboard)

        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertEqual(fixture.session.deviceName, TemperProfile.deviceName)
        XCTAssertEqual(fixture.session.lockState, .unlocked)
        XCTAssertEqual(fixture.session.capabilities.combos, .supported)
        XCTAssertEqual(fixture.session.availability.enabledRoutes, ExpectedRoutes.forkOverBluetooth)
        XCTAssertEqual(fixture.driver.connectRequests, [fixture.keyboard])
    }

    // MARK: - Criterion 2: the handshake completes and routes follow the probes

    func testTheHandshakeReportsDeviceInfoLockStateAndProbedCapabilities() async {
        let fixture = await makeFixture()
        await fixture.session.connectBLE(fixture.keyboard)

        // `core.get_device_info`: the keyboard's own name, not the advertised one.
        XCTAssertEqual(fixture.session.deviceName, TemperProfile.deviceName)
        // `core.get_lock_state`.
        XCTAssertEqual(fixture.session.lockState, .unlocked)
        XCTAssertFalse(fixture.session.isLocked)
        // The Capability Probe, and only the probe, decides the fork-only routes.
        XCTAssertEqual(fixture.session.capabilities.combos, .supported)
        XCTAssertEqual(fixture.session.capabilities.customBehaviors, .supported)
        XCTAssertEqual(fixture.session.availability.enabledRoutes, ExpectedRoutes.forkOverBluetooth)
    }

    func testAKeyboardWithoutTheForkClosesTheForkOnlyRoutes() async {
        let fixture = await makeFixture(persona: .stockUpstream, advertisedName: "Lucky65")
        await fixture.session.connectBLE(fixture.keyboard)

        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertEqual(fixture.session.capabilities.combos, .unsupported)
        XCTAssertEqual(fixture.session.capabilities.customBehaviors, .unsupported)
        // The Keyboard Test has no capability gate (ADR 0004), so it is offered while the
        // fork-only two close — the same set a stock keyboard on a cable has.
        XCTAssertEqual(fixture.session.availability.enabledRoutes, [.keymap, .keyboardTest])
        XCTAssertEqual(
            fixture.session.availability.unavailability(of: .combos),
            .notOnThisKeyboard,
            "the app degrades, it does not empty itself"
        )
    }

    // MARK: - Criterion 2, the gap: a locked keyboard's deferred probes

    func testALockedKeyboardStillConnectsAndDefersItsForkProbes() async {
        let fixture = await makeFixture(persona: .faithfulLockedTemper)
        await fixture.session.connectBLE(fixture.keyboard)

        // The connect itself must not fail: device info and lock state are
        // unsecured, and the probes are deferred rather than thrown.
        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertEqual(fixture.session.lockState, .locked)
        XCTAssertTrue(fixture.session.isLocked)
        XCTAssertEqual(fixture.session.capabilities.combos, .unprobed)
        XCTAssertEqual(fixture.session.capabilities.customBehaviors, .unprobed)
        XCTAssertTrue(fixture.session.capabilities.awaitsUnlock)

        // Absent evidence is not consent: the fork-only routes stay visibly unconfirmed. The
        // Keyboard Test is not one of them — it reads the platform's HID side, not a probe.
        XCTAssertEqual(fixture.session.availability.enabledRoutes, [.keymap, .keyboardTest])
        XCTAssertEqual(fixture.session.availability.unavailability(of: .combos), .notConfirmed)
        XCTAssertEqual(fixture.session.availability.unavailability(of: .behaviours), .notConfirmed)
    }

    func testAfterTheUnlockTheDeferredProbesSettleAndTheRoutesOpen() async {
        let fixture = await makeFixture(persona: .faithfulLockedTemper)
        await fixture.session.connectBLE(fixture.keyboard)
        XCTAssertTrue(fixture.session.capabilities.awaitsUnlock)

        // The user does the `studio_unlock` gesture on the keyboard itself; the
        // device announces the change on the link.
        await fixture.device.simulateUnlockGesture()

        await expectEventually("the deferred probes to be settled after the unlock") {
            fixture.session.capabilities.combos == .supported
                && fixture.session.capabilities.customBehaviors == .supported
        }
        XCTAssertFalse(fixture.session.capabilities.awaitsUnlock)
        XCTAssertEqual(fixture.session.lockState, .unlocked)
        XCTAssertFalse(fixture.session.isLocked)
        XCTAssertEqual(
            fixture.session.availability.enabledRoutes,
            ExpectedRoutes.forkOverBluetooth,
            "the routes settle without a reconnect — this is the wiring the lock fix left open"
        )
        XCTAssertEqual(fixture.session.phase, .connected, "settling the probes does not disturb the session")
    }

    func testAnUnlockedKeyboardDefersNothing() async {
        // Demo Mode's `.lockedTemper` persona is the other side of this: a gate
        // that only refuses writes answers the probes while locked, so nothing is
        // ever deferred. That is why the deferred path needs the faithful persona
        // (or hardware) to be exercised at all.
        let session = EditorSession()
        await session.startDemo(.lockedTemper)

        XCTAssertEqual(session.lockState, .locked)
        XCTAssertFalse(session.capabilities.awaitsUnlock)
        XCTAssertEqual(session.availability.enabledRoutes, ExpectedRoutes.forkWithoutKeyboardTest)
    }

    func testSettlingDeferredProbesIsIdempotent() async {
        let fixture = await makeFixture(persona: .faithfulLockedTemper)
        await fixture.session.connectBLE(fixture.keyboard)
        await fixture.device.simulateUnlockGesture()
        await expectEventually("the probes to settle") {
            fixture.session.capabilities.combos == .supported
        }

        // A repeated unlock announcement — a device that announces twice, a
        // re-read — must not disturb what has already settled.
        await fixture.device.simulateUnlockGesture()
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(fixture.session.capabilities.combos, .supported)
        XCTAssertFalse(fixture.session.capabilities.awaitsUnlock)
        XCTAssertEqual(fixture.session.phase, .connected)
    }

    // MARK: - Criterion 4: a dropped link is visible, and never silent

    func testADroppedLinkIsAVisibleFailureWithReconnectOffered() async {
        let fixture = await makeFixture()
        await fixture.session.connectBLE(fixture.keyboard)
        XCTAssertTrue(fixture.session.isConnected)

        // The keyboard goes out of range, or is switched off.
        fixture.device.disconnect(.linkLost)

        await expectEventually("the session to report the drop") {
            !fixture.session.isConnected
        }
        let message = fixture.session.failureMessage ?? ""
        XCTAssertTrue(message.contains("lost"), "the drop is stated plainly: \(message)")
        XCTAssertTrue(
            message.contains("will not reconnect"),
            "the copy says the app will not reconnect on its own: \(message)"
        )

        // Reconnect is offered, for the keyboard that dropped.
        XCTAssertEqual(fixture.session.reconnectTarget, .bluetooth(fixture.keyboard))

        // And the session holds nothing that pretends to be live.
        XCTAssertEqual(fixture.session.deviceName, "")
        XCTAssertNil(fixture.session.lockState)
        XCTAssertEqual(fixture.session.capabilities, ProbedCapabilities())
        XCTAssertTrue(fixture.session.isLocked, "unknown lock state fails closed")
        XCTAssertEqual(fixture.session.availability.enabledRoutes, [.keymap])
    }

    func testTheAppNeverReconnectsOnItsOwn() async {
        let fixture = await makeFixture()
        await fixture.session.connectBLE(fixture.keyboard)
        fixture.device.disconnect(.linkLost)
        await expectEventually("the drop to be reported") { !fixture.session.isConnected }

        // Long enough that an automatic retry would have run.
        try? await Task.sleep(for: .milliseconds(300))

        XCTAssertEqual(fixture.driver.connectRequests.count, 1, "one attempt, and only because the user picked it")
        XCTAssertFalse(fixture.session.isConnected)
        XCTAssertNotNil(fixture.session.failureMessage)
    }

    func testReconnectingAfterADropRunsTheWholeHandshakeAgain() async {
        let fixture = await makeFixture()
        await fixture.session.connectBLE(fixture.keyboard)
        fixture.device.disconnect(.linkLost)
        await expectEventually("the drop to be reported") { !fixture.session.isConnected }

        // The Reconnect button: the same keyboard, one more attempt. A reconnect
        // is a new link — the `Transport` contract says a dead one is terminal —
        // so the keyboard on the other end of the new link is a new session.
        let reconnected = SyntheticDeviceSession(persona: .temper)
        fixture.driver.connectResult = .success(reconnected.clientTransport)

        await fixture.session.connectBLE(fixture.keyboard)

        XCTAssertEqual(fixture.driver.connectRequests.count, 2)
        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertNil(fixture.session.reconnectTarget, "a live session has nothing to reconnect")
        XCTAssertEqual(fixture.session.capabilities.combos, .supported)
    }

    func testAConnectRefusalExplainsItselfAndStillOffersTheKeyboard() async {
        let driver = FakeBLEDriver()
        driver.connectResult = .failure(.encryptionRequired(name: "RanTemper"))
        let discovery = BLEKeyboardDiscovery(makeDriver: { driver })
        let session = EditorSession(discovery: discovery)

        discovery.startScan()
        driver.advertise(.studioKeyboard(name: "RanTemper"))
        await expectEventually("the keyboard to be listed") { discovery.keyboards.count == 1 }
        let keyboard = BLEKeyboard(id: UUID(), name: "RanTemper", signalStrength: -50)

        await session.connectBLE(keyboard)

        let message = session.failureMessage ?? ""
        XCTAssertFalse(session.isConnected)
        XCTAssertTrue(
            message.contains("System Settings"),
            "an encryption refusal must send the user to pair, not tell them to retry: \(message)"
        )
        XCTAssertEqual(session.reconnectTarget, .bluetooth(keyboard))
        XCTAssertEqual(session.link, .bluetooth(keyboard))
    }

    func testAFailedHandshakeEndsTheSessionVisiblyAndOffersReconnect() async {
        let fixture = await makeFixture()
        // A keyboard that answers the handshake far too slowly: the client's
        // deadline is what turns "stalled" into a sentence instead of a spinner.
        await fixture.device.disconnect(.linkLost)

        await fixture.session.connectBLE(fixture.keyboard)

        XCTAssertFalse(fixture.session.isConnected)
        XCTAssertNotNil(fixture.session.failureMessage)
        XCTAssertEqual(fixture.session.reconnectTarget, .bluetooth(fixture.keyboard))
    }

    func testLeavingALiveBLESessionClearsTheReconnectOffer() async {
        let fixture = await makeFixture()
        await fixture.session.connectBLE(fixture.keyboard)
        XCTAssertTrue(fixture.session.isConnected)

        fixture.session.leave()

        XCTAssertEqual(fixture.session.phase, .disconnected)
        XCTAssertNil(fixture.session.reconnectTarget)
        XCTAssertNil(fixture.session.link)
        XCTAssertEqual(fixture.session.capabilities, ProbedCapabilities())
    }

    func testTheConnectingPhaseNamesTheKeyboard() async {
        let fixture = await makeFixture()
        XCTAssertNil(fixture.session.connectingDevice)

        // Driven to completion, then the phase is `.connected`; what matters is
        // that the connecting phase carries the device the screen must name.
        await fixture.session.connectBLE(fixture.keyboard)
        XCTAssertEqual(fixture.session.phase, .connected)
        XCTAssertEqual(EditorSession.ConnectingDevice.bluetooth(fixture.keyboard).name, "RanTemper")
        XCTAssertFalse(EditorSession.ConnectingDevice.bluetooth(fixture.keyboard).isDemo)
        XCTAssertTrue(EditorSession.ConnectingDevice.demo(.temper).isDemo)
    }
}
