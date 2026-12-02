import XCTest
@testable import Tempered

/// Ticket 06's session-level half: the **Disconnect** control's vocabulary, and the
/// three answers to its confirm — Save and…, Discard and…, Cancel.
///
/// The pending-ending machinery is not new (`SessionEnding.swift`, pinned in
/// `UnsavedChangesFlowTests` over Demo Mode). What this file adds is the half the
/// *control* needs and Demo Mode cannot prove:
///
/// - the verb. A synthetic device is **left**, the user's own keyboard is
///   **disconnected** — one vocabulary function read by the toolbar, the app menu
///   and the confirm, so the three cannot disagree;
/// - a real keyboard session, over the same fake-cable fixture the USB connect
///   tests use, so the confirm's words and the branch semantics are pinned on the
///   hardware path rather than only on Demo Mode's;
/// - the teardown: after Disconnect the session holds nothing of the keyboard it
///   was talking to (`deviceName`, lock state, capabilities, client), which is what
///   makes returning to the connect screen a clean state rather than a half one.
///
/// What a unit test cannot prove is the control itself — that a click on the toolbar
/// button or the app menu item reaches `requestDisconnect()`. That is
/// `DisconnectUITests`, and the flow is in the lint-enforced map
/// (`CriticalFlows.swift`).
@MainActor
final class DisconnectTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Fixtures

    /// A live Demo Mode session — a Synthetic Device the app itself started.
    private func startDemo() async throws -> EditorSession {
        let session = EditorSession()
        await session.startDemo(.temper)
        XCTAssertEqual(session.phase, .connected)
        XCTAssertTrue(session.isDemo)
        return session
    }

    /// A live **keyboard** session: a Synthetic Temper on the other end of a fake USB
    /// cable, through the real connect sequence.
    ///
    /// The same fixture `SerialSessionConnectTests` drives, and for the same reason:
    /// IOKit is the one thing a unit test cannot attach, so everything above the
    /// driver — the handshake, the session, the ending — is the code the app runs.
    private func startKeyboard() async throws
        -> (session: EditorSession, device: SyntheticDeviceSession)
    {
        let device = SyntheticDeviceSession(persona: .temper)
        let driver = FakeSerialDriver()
        driver.descriptions = [.cdcACMKeyboard(productName: "RanTemper")]
        driver.connectResult = .success(device.clientTransport)

        let discovery = SerialPortDiscovery(makeDriver: { driver }, refreshInterval: .zero)
        let session = EditorSession(serialPorts: discovery)
        discovery.start()
        await expectEventually("RanTemper to be listed") { discovery.ports.count == 1 }
        await session.connectSerial(discovery.ports[0])

        XCTAssertEqual(session.phase, .connected)
        XCTAssertFalse(session.isDemo, "a keyboard is not a demo, and its exit says so")
        return (session, device)
    }

    /// Writes `keycode` into key `position` of layer 0 — the write the Synthetic
    /// Temper answers with `unsaved_changes_status_changed(true)`.
    private func writeKey(_ position: Int, keycode: UInt32, using client: StudioClient) async throws {
        _ = try await client.setLayerBinding(
            layerID: 0,
            keyPosition: Int32(position),
            binding: .with {
                $0.behaviorID = Int32(TemperBehaviour.keyPress.localID)
                $0.param1 = keycode
            }
        )
    }

    /// What the keyboard itself holds at one position, read from the device rather
    /// than from the session — after a session ends there is no client left to ask.
    private func deviceBinding(_ position: Int, of device: SyntheticDeviceSession) async -> BindingValue {
        BindingValue(await device.device.keymap.layers[0].bindings[position])
    }

    /// How many `keymap.*` requests of one kind the device was asked to answer.
    private func keymapRequests(
        _ kind: KeymapRequestKind,
        on device: SyntheticDeviceSession
    ) async -> Int {
        await device.device.requestLog.filter { request in
            guard case .keymap(let keymap) = request.subsystem else { return false }
            switch (kind, keymap.requestType) {
            case (.save, .saveChanges?), (.discard, .discardChanges?): return true
            default: return false
            }
        }.count
    }

    private enum KeymapRequestKind { case save, discard }

    // MARK: - Criterion 1: the control's word is the session's word

    /// The exit is **Disconnect** on the user's keyboard and **Leave Demo Mode** on a
    /// synthetic one. It is one function on the session so the toolbar button, the app
    /// menu item and the confirm's buttons cannot drift into three spellings — and so
    /// the confirm still says *Leave* where v1 taught Demo Mode users to.
    func testTheExitIsSpelledDisconnectForAKeyboardAndLeaveForADemo() async throws {
        let demo = try await startDemo()
        XCTAssertEqual(demo.endingVerb, "Leave", "a synthetic device is left, not disconnected")
        XCTAssertEqual(demo.disconnectTitle, "Leave Demo Mode")

        let keyboard = try await startKeyboard()
        XCTAssertEqual(
            keyboard.session.endingVerb, "Disconnect",
            "the user's own keyboard is disconnected — never \"left\""
        )
        XCTAssertEqual(keyboard.session.disconnectTitle, "Disconnect")
    }

    // MARK: - Criterion 2: nothing unsaved, nothing to ask

    /// A clean session returns to the connect screen at once, and the session keeps
    /// nothing of the keyboard it was talking to.
    ///
    /// The teardown is the criterion: `deviceName`, the lock state and the probed
    /// capabilities are facts about the keyboard that just went away, and a connect
    /// screen showing the previous device's name — or a next session opening a route
    /// on the previous keyboard's probes — would be a lie the user could not see.
    func testDisconnectingWithNothingUnsavedEndsTheSessionAndClearsWhatItOwned() async throws {
        let keyboard = try await startKeyboard()
        let session = keyboard.session

        XCTAssertEqual(session.deviceName, "RanTemper")
        XCTAssertEqual(session.lockState, .unlocked)
        XCTAssertEqual(session.capabilities.combos, .supported)
        XCTAssertEqual(session.capabilities.customBehaviors, .supported)
        XCTAssertNotNil(session.studioClient, "a live session has a client")
        XCTAssertTrue(session.unsavedChanges.isClean)

        session.requestDisconnect()

        XCTAssertNil(session.pendingEnding, "a clean session has nothing to ask about")
        XCTAssertEqual(session.phase, .disconnected)
        XCTAssertFalse(session.isConnected)
        XCTAssertEqual(session.deviceName, "", "the previous keyboard's name does not survive it")
        XCTAssertNil(session.lockState, "nor does its lock state: unknown is not carried either")
        XCTAssertEqual(
            session.capabilities, ProbedCapabilities(),
            "nor do its probed capabilities: the next session proves its own (ADR 0002)"
        )
        XCTAssertNil(session.studioClient, "the client goes with the session")
        XCTAssertNil(session.deviceProfile, "and the profile recognition it earned")
        XCTAssertNil(session.link)
        XCTAssertFalse(session.isDemo)
        XCTAssertTrue(session.unsavedChanges.isClean)
    }

    // MARK: - Criterion 3: Cancel, and Discard and Disconnect

    /// Cancel keeps everything; Discard and Disconnect reloads the keyboard's NVS
    /// **before** the session ends.
    ///
    /// The ordering is the point. A branch that ended the session first would leave the
    /// keyboard with RAM-only edits nobody was told about; the device's own log and
    /// its own keymap are how that is asserted here, because after the session ends
    /// there is no client left to ask.
    func testCancelKeepsTheSessionAndDiscardAndDisconnectReloadsNVSThenLeaves() async throws {
        let keyboard = try await startKeyboard()
        let session = keyboard.session
        let client = try XCTUnwrap(session.studioClient)
        let shipped = await deviceBinding(0, of: keyboard.device)

        try await writeKey(0, keycode: 0x04, using: client)
        await expectEventually("the keymap to be announced unsaved") {
            session.unsavedChanges.hasUnsavedChanges(.keymap)
        }
        let edited = await deviceBinding(0, of: keyboard.device)
        XCTAssertNotEqual(edited, shipped, "the edit is on the keyboard's RAM")

        // Cancel: the session stays exactly as it was, edits and all.
        session.requestDisconnect()
        XCTAssertEqual(session.pendingEnding, .disconnect, "the warning is the interruption")
        await session.resolveEnding(.cancel)
        XCTAssertNil(session.pendingEnding)
        XCTAssertEqual(session.phase, .connected, "Cancel keeps the session")
        XCTAssertEqual(session.deviceName, "RanTemper")
        XCTAssertTrue(session.unsavedChanges.hasUnsavedChanges(.keymap), "and its edits")

        // Discard and Disconnect: the keyboard reloads its NVS, then the session ends.
        session.requestDisconnect()
        await session.resolveEnding(.discard)

        XCTAssertNil(session.pendingEnding)
        XCTAssertEqual(session.phase, .disconnected)
        let discards = await keymapRequests(.discard, on: keyboard.device)
        XCTAssertEqual(discards, 1, "the discard reached the keyboard before the session ended")
        let reloaded = await deviceBinding(0, of: keyboard.device)
        XCTAssertEqual(
            reloaded, shipped,
            "the keyboard's RAM is its NVS again, not the edit nobody confirmed"
        )
    }

    /// Save and Disconnect writes NVS **before** the session ends, and the keyboard
    /// keeps the edit — which is what "save" means once the app has gone away.
    func testSaveAndDisconnectWritesNVSThenLeaves() async throws {
        let keyboard = try await startKeyboard()
        let session = keyboard.session
        let client = try XCTUnwrap(session.studioClient)
        let shipped = await deviceBinding(0, of: keyboard.device)

        try await writeKey(0, keycode: 0x04, using: client)
        await expectEventually("the keymap to be announced unsaved") {
            session.unsavedChanges.hasUnsavedChanges(.keymap)
        }

        session.requestDisconnect()
        XCTAssertEqual(session.pendingEnding, .disconnect)
        await session.resolveEnding(.save)

        XCTAssertNil(session.pendingEnding)
        XCTAssertEqual(session.phase, .disconnected)
        let saves = await keymapRequests(.save, on: keyboard.device)
        XCTAssertEqual(saves, 1, "the save reached the keyboard before the session ended")
        let persisted = await deviceBinding(0, of: keyboard.device)
        XCTAssertNotEqual(
            persisted, shipped,
            "a saved edit is the keyboard's NVS now, so it survives the session"
        )
    }
}
