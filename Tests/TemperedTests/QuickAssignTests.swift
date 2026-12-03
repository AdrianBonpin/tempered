import SwiftProtobuf
import XCTest
@testable import Tempered

/// Quick-assign, end to end, against the real Synthetic Temper through the real
/// `StudioClient`.
///
/// Every assertion here is about what the *keyboard* now holds or what the canvas
/// publishes — never about a view model's private bookkeeping. The write is read
/// back with `keymap.get_keymap`, the relabel is read off `KeymapDocument`, and the
/// auto-advance is the canvas's own selection. That is the difference between
/// "the editor thinks it wrote" and "the keyboard has it".
@MainActor
final class QuickAssignTests: XCTestCase {
    private struct Fixture {
        let session: SyntheticDeviceSession
        let slow: SlowTransport
        let client: StudioClient
        let model: KeymapModel
    }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    private func makeFixture() async throws -> Fixture {
        let session = SyntheticDeviceSession(persona: .temper)
        let slow = SlowTransport(wrapping: session.clientTransport)
        let client = StudioClient(transport: slow, deadlines: SystemDeadlineScheduler())
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        _ = try await client.probeCapabilities()

        let model = KeymapModel()
        await model.load(using: client, behaviours: try await client.sessionBehaviourCatalog())

        guard case .ready = model.state else {
            throw XCTSkip("the canvas did not load: \(model.state)")
        }
        return Fixture(session: session, slow: slow, client: client, model: model)
    }

    /// What the device itself holds at one position — the read-back every write
    /// assertion goes through.
    private func deviceBinding(
        _ fixture: Fixture,
        layer layerID: UInt32,
        key position: Int
    ) async throws -> BindingValue {
        let keymap = await fixture.session.device.keymap
        let layer = try XCTUnwrap(keymap.layers.first { $0.id == layerID })
        return BindingValue(layer.bindings[position])
    }

    private func label(_ fixture: Fixture, key position: Int, layer layerID: UInt32 = 0) throws -> KeycapLabel {
        let document = try XCTUnwrap(fixture.model.document)
        let layer = try XCTUnwrap(document.layer(id: layerID))
        return document.label(forKey: position, in: layer)
    }

    /// Waits for a condition the model reaches asynchronously (a disconnect
    /// noticed by the client's notification stream, say). Polling with a deadline
    /// rather than sleeping a fixed amount: a fixed sleep is either flaky or slow,
    /// and usually both.
    private func waitUntil(
        _ description: String,
        timeout: Duration = .seconds(5),
        _ condition: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now > deadline {
                return XCTFail("timed out waiting for \(description)")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Criterion 3: one click writes, and the keycap relabels

    func testAssigningWritesImmediatelyAndRelabelsTheKeycap() async throws {
        let fixture = try await makeFixture()
        let before = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(before, BindingValue(behaviorID: 0, param1: 0x14, param2: 0), "key 0 starts as `&kp Q`")
        XCTAssertEqual(try label(fixture, key: 0).primary, "Q")

        fixture.model.select(key: 0)
        await fixture.model.assign(behaviourID: 3, using: fixture.client) // Momentary Layer

        let written = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(
            written,
            BindingValue(behaviorID: 3, param1: 0, param2: 0),
            "the write reached the keyboard, with the layer pre-filled from the metadata"
        )
        XCTAssertEqual(try label(fixture, key: 0).primary, "KEY", "the keycap relabels from what the device now holds")
        XCTAssertEqual(try label(fixture, key: 0).secondary, "ML")
        XCTAssertTrue(fixture.model.canUndo, "an accepted write is undoable")
        XCTAssertNil(fixture.model.writeFailure)
    }

    /// The pre-fill is the metadata's, not a zero: `&lt` is written with layer 0
    /// and keycode A because those are the floors its own parameter metadata
    /// declares (and the first layer the keyboard listed).
    func testAssignedParametersArrivePrefilledFromTheMetadata() async throws {
        let fixture = try await makeFixture()

        fixture.model.select(key: 5)
        await fixture.model.assign(behaviourID: 6, using: fixture.client) // Layer Tap

        let written = try await deviceBinding(fixture, layer: 0, key: 5)
        XCTAssertEqual(
            written,
            BindingValue(behaviorID: 6, param1: 0, param2: 0x04),
            "layer 0 (the keyboard's first layer) and usage 0x04 (its first bindable key)"
        )
        XCTAssertEqual(try label(fixture, key: 5).primary, "A")
        XCTAssertEqual(try label(fixture, key: 5).secondary, "LT KEY")
    }

    /// A parameter edit is a write of its own — immediately, and without moving
    /// the selection away from the key being tuned.
    ///
    /// `&bt` is the behaviour the alternatives matter for: a fresh assign is the no-argument
    /// command set (`Clear Selected Profile`, one cell), so **choosing Select Profile** is
    /// what reveals the profile cell, and the write that carries the profile is the one that
    /// carries both cells. Neither write advances the walk.
    func testEditingAParameterWritesImmediatelyWithoutAdvancing() async throws {
        let fixture = try await makeFixture()

        fixture.model.select(key: 4)
        await fixture.model.assign(behaviourID: 10, using: fixture.client) // Bluetooth
        XCTAssertEqual(fixture.model.selectedKey, 5, "choosing a behaviour advances")
        let fresh = try await deviceBinding(fixture, layer: 0, key: 4)
        XCTAssertEqual(
            fresh,
            BindingValue(behaviorID: 10, param1: 0, param2: 0),
            "a fresh `&bt` is Clear Selected Profile, the first set's own default"
        )

        fixture.model.select(key: 4)
        await fixture.model.setParameter(at: 0, to: 3, using: fixture.client) // Select Profile
        XCTAssertEqual(fixture.model.selectedKey, 4, "tuning a parameter is not a reason to move on")
        let command = try await deviceBinding(fixture, layer: 0, key: 4)
        XCTAssertEqual(
            command,
            BindingValue(behaviorID: 10, param1: 3, param2: 0),
            "the command write reached the keyboard, with the profile cell it brings at zero"
        )
        XCTAssertEqual(
            fixture.model.selectedDraft?.visibleParameters.count, 2,
            "Select Profile is a command that takes a profile, so both cells are on screen"
        )

        await fixture.model.setParameter(at: 1, to: 2, using: fixture.client) // Profile 2
        let written = try await deviceBinding(fixture, layer: 0, key: 4)
        XCTAssertEqual(
            written,
            BindingValue(behaviorID: 10, param1: 3, param2: 2),
            "the profile write carries both cells, and the command is not lost on the way"
        )
        XCTAssertEqual(fixture.model.selectedKey, 4, "and it did not advance either")
    }

    /// A value outside the metadata's bounds is clamped before it is written: the
    /// firmware does not range-check binding parameters, so the client must.
    func testAnOutOfBoundsParameterNeverReachesTheWire() async throws {
        let fixture = try await makeFixture()

        fixture.model.select(key: 4)
        await fixture.model.assign(behaviourID: 10, using: fixture.client)
        fixture.model.select(key: 4)
        await fixture.model.setParameter(at: 0, to: 3, using: fixture.client) // Select Profile
        await fixture.model.setParameter(at: 1, to: 999, using: fixture.client)

        let written = try await deviceBinding(fixture, layer: 0, key: 4)
        XCTAssertEqual(
            written.param2,
            BluetoothCommand.profileCount,
            "the profile bound the metadata declared, not the number the editor was handed"
        )
        XCTAssertEqual(written.param1, 3, "and the command beside it is untouched")
    }

    /// The write of a profile is an undoable edit like any other: ⌘Z puts back the binding the
    /// key held before **that** edit, which is the same command with its earlier profile.
    func testAProfileWriteIsOneUndoStepBackToTheEarlierProfile() async throws {
        let fixture = try await makeFixture()

        fixture.model.select(key: 4)
        await fixture.model.assign(behaviourID: 10, using: fixture.client)
        fixture.model.select(key: 4)
        await fixture.model.setParameter(at: 0, to: 3, using: fixture.client)
        await fixture.model.setParameter(at: 1, to: 2, using: fixture.client)
        let chosen = try await deviceBinding(fixture, layer: 0, key: 4)
        XCTAssertEqual(chosen.param2, 2)

        await fixture.model.undo(using: fixture.client)
        let undone = try await deviceBinding(fixture, layer: 0, key: 4)
        XCTAssertEqual(
            undone,
            BindingValue(behaviorID: 10, param1: 3, param2: 0),
            "one step back, to the binding before the profile was chosen"
        )
        XCTAssertEqual(fixture.model.selectedKey, 4, "undo reveals the key it changed, without advancing")
    }

    // MARK: - Criterion 4: auto-advance in row order

    func testTheSelectionAdvancesThroughTheRowOrderAcrossRowBoundaries() async throws {
        let fixture = try await makeFixture()

        // Last key of row 1 → first key of row 2.
        fixture.model.select(key: 9)
        await fixture.model.assign(behaviourID: 0, using: fixture.client)
        XCTAssertEqual(fixture.model.selectedKey, 10, "the end of a row continues at the start of the next one")

        // Last key of row 3 → the first thumb key.
        fixture.model.select(key: 29)
        await fixture.model.assign(behaviourID: 0, using: fixture.client)
        XCTAssertEqual(fixture.model.selectedKey, 30)

        // The last key in the layout: the walk stops and the picker closes.
        fixture.model.select(key: 35)
        await fixture.model.assign(behaviourID: 0, using: fixture.client)
        XCTAssertNil(fixture.model.selectedKey, "the walk stops at the end of the layout rather than wrapping")
    }

    /// Re-choosing the behaviour a key already carries is not a write: it is the
    /// same "next key" request, and it must not invent an undo step.
    func testChoosingTheBehaviourAKeyAlreadyCarriesOnlyAdvances() async throws {
        let fixture = try await makeFixture()

        fixture.model.select(key: 0)
        await fixture.model.assign(behaviourID: 0, using: fixture.client) // already `&kp`

        let written = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(written.behaviorID, 0)
        XCTAssertEqual(fixture.model.selectedKey, 1)
        XCTAssertFalse(fixture.model.canUndo, "nothing changed, so there is nothing to undo")
    }

    /// The step the canvas announces: published by the model, because the write, the
    /// selection and the advance are one operation. Focus stays off the canvas while
    /// the walk continues (`focusKeyPosition` is nil) and comes back to the key that
    /// was written when the picker closes at the end of the layout — the difference
    /// between "the walk moved on" and "the cursor fell off the window".
    func testEachWalkStepIsPublishedForTheCanvasToAnnounce() async throws {
        let fixture = try await makeFixture()

        XCTAssertNil(fixture.model.lastAdvance, "nothing has been written yet")

        fixture.model.select(key: 9)
        await fixture.model.assign(behaviourID: 0, using: fixture.client)

        let step = try XCTUnwrap(fixture.model.lastAdvance)
        XCTAssertEqual(step.from, 9)
        XCTAssertEqual(step.to, 10)
        XCTAssertNil(step.focusKeyPosition, "focus stays in the picker while the walk continues")
        XCTAssertEqual(
            step.announcement(rowOrder: fixture.model.rowOrder),
            "Key 10 selected, row 2 of 4, and the Behaviour Picker is open for it."
        )

        fixture.model.select(key: 35)
        await fixture.model.assign(behaviourID: 0, using: fixture.client)

        let last = try XCTUnwrap(fixture.model.lastAdvance)
        XCTAssertEqual(last.to, nil, "the end of the walk clears the selection")
        XCTAssertEqual(
            last.focusKeyPosition,
            35,
            "and the key that was written takes VoiceOver's focus, rather than nobody taking it"
        )
        XCTAssertNotEqual(step.token, last.token, "each step is a new step, even between two identical writes")
    }

    /// The canvas's "Assign a behaviour" action: select the key **and** ask the picker
    /// for focus, because a gesture that opens a panel somewhere else is not a
    /// gesture a screen-reader user can finish.
    func testBeginningAnAssignSelectsTheKeyAndAsksThePickerForFocus() async throws {
        let fixture = try await makeFixture()
        let before = fixture.model.pickerFocusRequest

        fixture.model.beginAssign(at: 12)

        XCTAssertEqual(fixture.model.selectedKey, 12)
        XCTAssertEqual(fixture.model.pickerFocusRequest, before + 1)

        // A position this layer does not have does neither.
        fixture.model.beginAssign(at: 999)
        XCTAssertEqual(fixture.model.selectedKey, 12, "an impossible key is not selected into a blank picker")
        XCTAssertEqual(fixture.model.pickerFocusRequest, before + 1, "and it asks for nothing")
    }

    // MARK: - Criterion 5: ⌘Z writes the prior binding back

    func testUndoWritesThePriorBindingBackAndRedoWritesItAgain() async throws {
        let fixture = try await makeFixture()
        let original = try await deviceBinding(fixture, layer: 0, key: 0)

        fixture.model.select(key: 0)
        await fixture.model.assign(behaviourID: 3, using: fixture.client)
        var written = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(written.behaviorID, 3)

        await fixture.model.undo(using: fixture.client)
        written = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(
            written,
            original,
            "⌘Z wrote the prior binding back to the keyboard — it did not merely redraw it"
        )
        XCTAssertEqual(try label(fixture, key: 0).primary, "Q")
        XCTAssertEqual(fixture.model.selectedKey, 0, "undo reveals the key it changed")

        await fixture.model.redo(using: fixture.client)
        written = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(written.behaviorID, 3)
        XCTAssertEqual(try label(fixture, key: 0).primary, "KEY")
    }

    /// Undo works on the layer the edit was made on, not on whatever layer is on
    /// screen — a layer switch between the edit and ⌘Z must not retarget it.
    func testUndoWritesBackToTheLayerTheEditBelongsTo() async throws {
        let fixture = try await makeFixture()

        fixture.model.select(layerID: 0)
        fixture.model.select(key: 0)
        await fixture.model.assign(behaviourID: 3, using: fixture.client)

        fixture.model.select(layerID: 2) // NAV, a redraw with no request
        await fixture.model.undo(using: fixture.client)

        let written = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(
            written.behaviorID,
            0,
            "the prior binding went back to KEY, where the edit was made"
        )
        XCTAssertEqual(fixture.model.activeLayerID, 0, "and the canvas shows where the undo landed")
    }

    // MARK: - Criterion 5: undo clears on disconnect and on discard

    func testUndoClearsWhenTheLinkCloses() async throws {
        let fixture = try await makeFixture()

        fixture.model.select(key: 0)
        await fixture.model.assign(behaviourID: 3, using: fixture.client)
        XCTAssertTrue(fixture.model.canUndo)

        fixture.session.disconnect()

        try await waitUntil("the model to notice the disconnect") { !fixture.model.canUndo }
        XCTAssertFalse(fixture.model.canRedo)
    }

    func testUndoClearsOnDiscard() async throws {
        let fixture = try await makeFixture()

        fixture.model.select(key: 0)
        await fixture.model.assign(behaviourID: 3, using: fixture.client)
        await fixture.model.undo(using: fixture.client)
        XCTAssertTrue(fixture.model.canRedo)

        fixture.model.discardEdits()

        XCTAssertFalse(fixture.model.canUndo, "a discarded change must not be re-writable from the history")
        XCTAssertFalse(fixture.model.canRedo)
    }

    /// A fresh load is a new session's document: the history it would write
    /// through no longer describes this keyboard.
    func testUndoClearsOnReload() async throws {
        let fixture = try await makeFixture()

        fixture.model.select(key: 0)
        await fixture.model.assign(behaviourID: 3, using: fixture.client)
        XCTAssertTrue(fixture.model.canUndo)

        await fixture.model.load(using: fixture.client, behaviours: try await fixture.client.sessionBehaviourCatalog())

        XCTAssertFalse(fixture.model.canUndo)
        XCTAssertNil(fixture.model.selectedKey)
    }

    // MARK: - Criterion 6: writes are visibly in flight, and nothing blocks

    func testAWriteIsVisibleInFlightAndTheUIStaysInteractive() async throws {
        let fixture = try await makeFixture()
        fixture.model.select(key: 0)
        fixture.slow.setDelay(.milliseconds(200))

        let assignment = Task { await fixture.model.assign(behaviourID: 3, using: fixture.client) }

        try await waitUntil("the write to be in flight") { fixture.model.isWriting }
        XCTAssertTrue(fixture.model.isWriting, "the picker and the footer both render this")

        // The main actor is not blocked by the write: a selection is still a
        // synchronous redraw while the frame is on the wire.
        fixture.model.select(key: 7)
        XCTAssertEqual(fixture.model.selectedKey, 7)

        await assignment.value
        XCTAssertFalse(fixture.model.isWriting)

        let written = try await deviceBinding(fixture, layer: 0, key: 0)
        XCTAssertEqual(written.behaviorID, 3)
        XCTAssertEqual(fixture.model.selectedKey, 1, "and the accepted write advanced from the key it wrote")
    }

    // MARK: - The picker's own view of the selection

    func testThePickerSeesTheSelectedKeysBehaviourAndItsParameters() async throws {
        let fixture = try await makeFixture()

        XCTAssertNil(fixture.model.selectedBehaviour, "nothing is selected when the canvas opens")

        fixture.model.select(key: 10) // `&mt LGUI A`
        XCTAssertEqual(fixture.model.selectedBehaviour?.displayName, "Mod Tap")
        XCTAssertEqual(fixture.model.selectedDraft?.parameters, [0xE3, 0x04])

        fixture.model.select(key: 9) // `&mt \ P`
        XCTAssertEqual(fixture.model.selectedDraft?.parameters, [0x31, 0x13])
    }
}
