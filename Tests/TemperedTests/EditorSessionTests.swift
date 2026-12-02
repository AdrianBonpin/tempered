import XCTest
@testable import Tempered

/// The session state machine, driven against the real Synthetic Device.
///
/// These are not view tests: `EditorSession` is the whole view model, and every
/// fact the shell displays (device name, lock state, probed capabilities, which
/// routes are open) is asserted here through the same handshake Demo Mode runs.
/// No `ScriptedTransport` is used, because the point is to prove the shell and the
/// device agree, not to re-test the client's correlation.
@MainActor
final class EditorSessionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testAFreshSessionIsTheConnectScreenWithEverythingClosed() {
        let session = EditorSession()
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertFalse(session.isConnected)
        XCTAssertFalse(session.isDemo)
        XCTAssertEqual(session.capabilities, ProbedCapabilities())
        XCTAssertTrue(session.isLocked, "an unknown lock state fails closed")
        XCTAssertEqual(session.availability.enabledRoutes, [.keymap])
    }

    func testDemoModeAgainstTheTemperProbesBothForkSubsystems() async {
        let session = EditorSession()
        await session.startDemo(.temper)

        XCTAssertEqual(session.phase, .connected)
        XCTAssertTrue(session.isConnected)
        XCTAssertTrue(session.isDemo, "a demo session is what makes the banner mandatory")
        XCTAssertEqual(session.demo, .temper)
        XCTAssertEqual(session.deviceName, TemperProfile.deviceName, "the name comes from core.get_device_info")

        XCTAssertEqual(session.capabilities.combos, .supported)
        XCTAssertEqual(session.capabilities.customBehaviors, .supported)
        XCTAssertEqual(session.availability.enabledRoutes, ExpectedRoutes.forkWithoutKeyboardTest)

        XCTAssertEqual(session.lockState, .unlocked, "the Temper persona ships unlocked")
        XCTAssertFalse(session.isLocked)
        XCTAssertEqual(session.lockSummary, "Unlocked — editing enabled")
    }

    func testDemoModeAgainstStockZMKCannotOpenTheForkOnlyRoutes() async {
        let session = EditorSession()
        await session.startDemo(.stockUpstream)

        XCTAssertEqual(session.phase, .connected)
        // The device answered RPC_NOT_FOUND to both probes; the routes follow the
        // probes, and nothing about the persona is consulted directly.
        XCTAssertEqual(session.capabilities.combos, .unsupported)
        XCTAssertEqual(session.capabilities.customBehaviors, .unsupported)
        XCTAssertTrue(session.availability.isEnabled(.keymap))
        XCTAssertFalse(session.availability.isEnabled(.combos))
        XCTAssertFalse(session.availability.isEnabled(.behaviours))
        XCTAssertEqual(session.availability.unavailability(of: .combos), .notOnThisKeyboard)
    }

    func testALockedDemoShowsTheLockAndTheSyntheticGestureReopensEditing() async {
        let session = EditorSession()
        await session.startDemo(.lockedTemper)

        XCTAssertEqual(session.phase, .connected)
        XCTAssertEqual(session.lockState, .locked)
        XCTAssertTrue(session.isLocked)
        XCTAssertEqual(session.lockSummary, "Locked — editing is paused")
        // True of `.lockedTemper` and only of it: that persona's gate is
        // `.writesOnly`, so the probes answer and the routes open while editing is
        // paused. A real Temper answers `UNLOCK_REQUIRED` to both probes, which is
        // why the client defers them (`LockedKeyboardSecuredRPCTests`).
        XCTAssertEqual(session.availability.enabledRoutes, ExpectedRoutes.forkWithoutKeyboardTest)

        await session.runSyntheticUnlock()

        XCTAssertEqual(session.lockState, .unlocked)
        XCTAssertFalse(session.isLocked)
        XCTAssertEqual(session.lockSummary, "Unlocked — editing enabled")
    }

    func testLeavingDemoReturnsToTheConnectScreen() async {
        let session = EditorSession()
        await session.startDemo(.temper)
        XCTAssertTrue(session.isDemo)

        session.leave()

        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertFalse(session.isConnected)
        XCTAssertFalse(session.isDemo)
        XCTAssertEqual(session.deviceName, "")
        XCTAssertEqual(session.capabilities, ProbedCapabilities())
        XCTAssertNil(session.lockState)
        XCTAssertEqual(session.availability.enabledRoutes, [.keymap])
    }

    func testStartingASecondDemoReplacesTheFirstSession() async {
        let session = EditorSession()
        await session.startDemo(.temper)
        await session.startDemo(.stockUpstream)

        XCTAssertEqual(session.phase, .connected)
        XCTAssertEqual(session.demo, .stockUpstream)
        XCTAssertEqual(session.capabilities.combos, .unsupported, "the second session's probe result is the one shown")
    }

    // MARK: - Failure copy

    func testTypedErrorsBecomeSentences() {
        XCTAssertTrue(EditorSession.describe(StudioError.unlockRequired).contains("locked"))
        XCTAssertTrue(EditorSession.describe(StudioError.transportClosed).contains("closed"))
        XCTAssertTrue(EditorSession.describe(StudioError.timedOut(after: .seconds(5))).contains("stopped answering"))
        XCTAssertFalse(EditorSession.describe(StudioError.unexpectedResponse).isEmpty)

        struct NotAStudioError: Error {}
        XCTAssertEqual(EditorSession.describe(NotAStudioError()), "The session could not start. Try again.")
    }

    // MARK: - Demo options

    func testDemoOptionsCoverBothFirmwareFamiliesAndTheLock() {
        XCTAssertEqual(DemoDeviceOption.all.map(\.id), ["temper", "locked-temper", "stock-zmk"])
        XCTAssertEqual(DemoDeviceOption.all.map(\.persona.firmware), [.temperFork, .temperFork, .stockUpstream])
        XCTAssertEqual(DemoDeviceOption.temper.persona.initialLockState, .unlocked)
        XCTAssertEqual(DemoDeviceOption.lockedTemper.persona.initialLockState, .locked)
        XCTAssertEqual(DemoDeviceOption.stockUpstream.persona.firmware, .stockUpstream)
        for option in DemoDeviceOption.all {
            XCTAssertFalse(option.title.isEmpty)
            XCTAssertFalse(option.detail.isEmpty)
        }
    }
}
