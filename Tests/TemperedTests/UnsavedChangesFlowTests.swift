import SwiftProtobuf
import XCTest
@testable import Tempered

/// The Unsaved Changes flow end to end, against the real Synthetic Temper through
/// the real `EditorSession` and `StudioClient`.
///
/// `UnsavedChangesTests` pins the model's rules over a scripted wire; these pin
/// the wiring the shell depends on: that an edit made in a live session reaches the
/// indicator through the keyboard's announcement, that Save really writes NVS (read
/// back by discarding into it), that Discard reloads from NVS and that the undo
/// history cannot outlive it, and that quitting or leaving asks before it loses
/// anything.
@MainActor
final class UnsavedChangesFlowTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A live Demo Mode session and the client a test edits through — the same
    /// session the connect screen's button starts, handshake and Capability Probe
    /// included.
    private func startDemo() async throws -> (session: EditorSession, client: StudioClient) {
        let session = EditorSession()
        await session.startDemo(.temper)
        XCTAssertEqual(session.phase, .connected)
        let client = try XCTUnwrap(session.studioClient, "a live session has a client")
        XCTAssertTrue(session.unsavedChanges.isClean, "a freshly booted keyboard has nothing unsaved")
        return (session, client)
    }

    /// Writes `keycode` into key `position` of layer 0 — one `set_layer_binding`,
    /// which is the write the Synthetic Device answers with
    /// `unsaved_changes_status_changed(true)`.
    @discardableResult
    private func writeKey(_ position: Int, keycode: UInt32, using client: StudioClient) async throws
        -> Zmk_Keymap_SetLayerBindingResponse
    {
        try await client.setLayerBinding(
            layerID: 0,
            keyPosition: Int32(position),
            binding: .with {
                $0.behaviorID = Int32(TemperBehaviour.keyPress.localID)
                $0.param1 = keycode
            }
        )
    }

    /// What the keyboard holds at one position, read back through the wire.
    private func deviceBinding(
        layer layerID: UInt32,
        key position: Int,
        using client: StudioClient
    ) async throws -> BindingValue {
        let keymap = try await client.getKeymap()
        let layer = try XCTUnwrap(keymap.layers.first { $0.id == layerID })
        return BindingValue(layer.bindings[position])
    }

    // MARK: - Criterion 1: an edit flips the indicator, by announcement

    func testAnEditInALiveSessionFlipsTheIndicator() async throws {
        let (session, client) = try await startDemo()
        let changes = session.unsavedChanges

        try await writeKey(0, keycode: 0x04, using: client) // A over the `Q` the Temper ships

        // The mechanism is the keyboard's announcement, not the app's memory of its
        // own write — `UnsavedChangesTests` pins that over a scripted wire. What is
        // proven here is that a live session's stream is wired to the indicator.
        await expectEventually("the keymap's unsaved changes to be announced") {
            changes.hasUnsavedChanges(.keymap)
        }
        XCTAssertEqual(changes.unsavedSubsystems, [.keymap])
        let keyboardAgrees = try await client.hasUnsavedChanges(.keymap)
        XCTAssertEqual(
            keyboardAgrees, true,
            "the keyboard agrees with the indicator: one RAM, one flag"
        )
        XCTAssertFalse(changes.isBusy)
    }

    func testTheIndicatorCoversEverySubsystemTheKeyboardReports() async throws {
        let (session, client) = try await startDemo()
        let changes = session.unsavedChanges

        // The keymap and the combo pool are independent flags on the keyboard, so
        // one edit in each is two unsaved subsystems and one bar.
        try await writeKey(0, keycode: 0x04, using: client)
        let combo = Zmk_Combos_Combo.with {
            $0.keyPositions = [0, 1]
            $0.binding = .with {
                $0.behaviorID = Int32(TemperBehaviour.keyPress.localID)
                $0.param1 = 0x05
            }
        }
        let added = try await client.request(
            .with { $0.combos = .with { $0.addCombo = .with { $0.combo = combo } } }
        )
        guard case .combos(let combos) = added.subsystem,
              case .addCombo(let result) = combos.responseType,
              case .ok? = result.result
        else {
            return XCTFail("the Synthetic Temper should accept a valid combo")
        }

        await expectEventually("both subsystems to be announced unsaved") {
            changes.unsavedSubsystems == [.keymap, .combos]
        }
        XCTAssertEqual(changes.summary, "the keymap and combos")
    }

    // MARK: - Criterion 2: Save persists, and the notification clears the indicator

    func testSaveWritesNVSAndTheIndicatorClearsOnTheNotification() async throws {
        let (session, client) = try await startDemo()
        let changes = session.unsavedChanges

        try await writeKey(0, keycode: 0x04, using: client)
        await expectEventually("the keymap to be announced unsaved") { changes.hasUnsavedChanges(.keymap) }

        await session.saveUnsavedChanges()

        await expectEventually("the keyboard to announce the save") { changes.isClean }
        XCTAssertNil(changes.failure)
        XCTAssertFalse(changes.isSaving)
        let stillSaved = try await client.hasUnsavedChanges(.keymap)
        XCTAssertEqual(
            stillSaved, false,
            "the keyboard's own flag agrees: nothing is ahead of NVS any more"
        )
    }

    func testASavedEditSurvivesADiscardSoTheSaveReachedNVS() async throws {
        let (session, client) = try await startDemo()
        let changes = session.unsavedChanges

        // Two edits: the first is saved, the second is discarded. Discard reloads
        // RAM from NVS, so whatever survives it is what the save wrote.
        try await writeKey(0, keycode: 0x04, using: client)
        await expectEventually("the keymap to be announced unsaved") { changes.hasUnsavedChanges(.keymap) }
        await session.saveUnsavedChanges()
        await expectEventually("the keyboard to announce the save") { changes.isClean }

        try await writeKey(1, keycode: 0x16, using: client)
        await expectEventually("the second edit to be announced") { changes.hasUnsavedChanges(.keymap) }
        await session.discardUnsavedChanges()
        await expectEventually("the keyboard to announce the discard") { changes.isClean }

        let savedKey = try await deviceBinding(layer: 0, key: 0, using: client)
        XCTAssertEqual(
            savedKey,
            BindingValue(behaviorID: 0, param1: 0x04, param2: 0),
            "the saved edit is what NVS holds, so the discard reloaded it rather than the stock `Q`"
        )
        let discardedKey = try await deviceBinding(layer: 0, key: 1, using: client)
        XCTAssertEqual(
            discardedKey,
            BindingValue(behaviorID: 0, param1: 0x1A, param2: 0),
            "the discarded edit is back to the `W` NVS held"
        )
    }

    // MARK: - Criterion 3: Discard reloads from NVS and drops the undo history

    func testDiscardReloadsFromNVSAndTheUndoHistoryDoesNotOutliveIt() async throws {
        let (session, client) = try await startDemo()
        let changes = session.unsavedChanges
        let model = KeymapModel()
        await model.load(using: client, behaviours: try await client.sessionBehaviourCatalog())
        XCTAssertTrue(model.canUndo == false, "a fresh load has no history")

        model.select(key: 0)
        await model.assign(behaviourID: TemperBehaviour.momentaryLayer.localID, using: client)
        XCTAssertTrue(model.canUndo, "the edit is undoable while it is unsaved")
        XCTAssertEqual(model.label(for: 0), "KEY")
        await expectEventually("the edit to be announced") { changes.hasUnsavedChanges(.keymap) }

        let generation = session.documentGeneration
        await session.discardUnsavedChanges()
        await expectEventually("the keyboard to announce the discard") { changes.isClean }

        // What the view does with the two signals a discard publishes: the undo
        // history goes (`discardEdits`), and the canvas re-reads its document
        // because the session's generation moved.
        XCTAssertEqual(
            session.documentGeneration, generation + 1,
            "a discard makes every route's document stale"
        )
        model.discardEdits()
        XCTAssertFalse(
            model.canUndo,
            "⌘Z must not be able to resurrect an edit the user just discarded"
        )

        await model.load(using: client, behaviours: try await client.sessionBehaviourCatalog())
        XCTAssertEqual(model.label(for: 0), "Q", "the canvas shows what NVS holds again")
    }

    // MARK: - Criterion 4: quitting or leaving with unsaved changes asks first

    func testLeavingWithUnsavedChangesAsksFirstAndDiscardThenLeaves() async throws {
        let (session, client) = try await startDemo()

        try await writeKey(0, keycode: 0x04, using: client)
        await expectEventually("the keymap to be announced unsaved") { session.unsavedChanges.hasUnsavedChanges(.keymap) }

        session.requestDisconnect()

        XCTAssertEqual(session.pendingEnding, .disconnect, "the warning is the interruption")
        XCTAssertEqual(session.phase, .connected, "nothing ends before the user has chosen")

        await session.resolveEnding(.cancel)
        XCTAssertNil(session.pendingEnding, "Cancel keeps the session, edits and all")
        XCTAssertEqual(session.phase, .connected)
        XCTAssertTrue(session.unsavedChanges.hasUnsavedChanges(.keymap))

        session.requestDisconnect()
        await session.resolveEnding(.save)
        XCTAssertNil(session.pendingEnding)

        // A clean session leaves without a question, which is the other half of
        // "asks first": it must not ask when there is nothing to lose.
        session.requestDisconnect()
        XCTAssertNil(session.pendingEnding, "a saved session has nothing to ask about")
        XCTAssertEqual(session.phase, .disconnected)
    }

    func testQuittingWithUnsavedChangesIsHeldUntilTheUserAnswers() async throws {
        let (session, client) = try await startDemo()

        // Nothing unsaved, nothing to hold: macOS may terminate at once.
        var cleanAnswer: Bool?
        XCTAssertTrue(
            session.requestQuit { cleanAnswer = $0 },
            "a clean session quits immediately"
        )
        XCTAssertNil(cleanAnswer, "nothing was held, so nothing needs answering")
        XCTAssertNil(session.pendingEnding)

        try await writeKey(0, keycode: 0x04, using: client)
        await expectEventually("the keymap to be announced unsaved") { session.unsavedChanges.hasUnsavedChanges(.keymap) }

        // macOS asks, and the app holds the termination: `false` is `.terminateLater`
        // and AppKit is blocked until the reply is called.
        var answer: Bool?
        XCTAssertFalse(
            session.requestQuit { answer = $0 },
            "a session with RAM-only edits must not terminate straight away"
        )
        XCTAssertEqual(session.pendingEnding, .quit)
        XCTAssertNil(answer, "the app has not answered yet — the user has not")

        await session.resolveEnding(.cancel)
        XCTAssertEqual(answer, false, "Cancel tells macOS not to terminate")
        XCTAssertNil(session.pendingEnding)
        XCTAssertEqual(session.phase, .connected, "and the session, edits and all, is still here")

        // Now the user quits and saves: the termination is released only after the
        // save landed.
        //
        // The release itself is synchronous with `resolveEnding`: the save's reply
        // resumes `saveUnsavedChanges`, and `finish` moves `pendingEnding` and calls
        // the reply before `resolveEnding` returns. The *indicator* is not, and must
        // not be read straight after: `save_changes` and the keyboard's
        // `unsaved_changes_status_changed(false)` are two frames, so the reply's
        // continuation and the notification pump's are two independent hops onto the
        // main actor whose order is not promised. So the flag is awaited, not sampled
        // — and a keyboard that answered the save and never announced still fails
        // here, which is the whole point of the wait.
        var savedAnswer: Bool?
        XCTAssertFalse(session.requestQuit { savedAnswer = $0 })
        await session.resolveEnding(.save)
        XCTAssertEqual(savedAnswer, true, "Save then Quit releases the termination")
        XCTAssertNil(session.pendingEnding)
        await expectEventually("the keyboard to announce the saved change") {
            session.unsavedChanges.isClean
        }
    }

    func testAQuitHeldByASessionThatEndsIsRefusedRatherThanLeftWaiting() async throws {
        let (session, client) = try await startDemo()
        try await writeKey(0, keycode: 0x04, using: client)
        await expectEventually("the keymap to be announced unsaved") { session.unsavedChanges.hasUnsavedChanges(.keymap) }

        var answer: Bool?
        XCTAssertFalse(session.requestQuit { answer = $0 })

        // The link dies while the question is on screen: there is no longer a
        // session to answer from, so the quit is refused instead of AppKit waiting
        // on a decision that can never come.
        session.leave()

        XCTAssertEqual(answer, false)
        XCTAssertNil(session.pendingEnding)
        XCTAssertTrue(session.unsavedChanges.isClean, "a session that ended holds no unsaved changes")
    }

    func testASessionThatEndsDropsTheIndicator() async throws {
        let (session, client) = try await startDemo()
        try await writeKey(0, keycode: 0x04, using: client)
        await expectEventually("the keymap to be announced unsaved") { session.unsavedChanges.hasUnsavedChanges(.keymap) }

        session.leave()

        XCTAssertTrue(session.unsavedChanges.isClean)
        XCTAssertNil(session.pendingEnding)
    }
}

private extension KeymapModel {
    /// The primary label of a key on the layer on screen, for the assertions above.
    func label(for position: Int) -> String? {
        guard let document, let layer = activeLayer else { return nil }
        return document.label(forKey: position, in: layer).primary
    }
}
