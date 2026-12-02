import SwiftProtobuf
import XCTest
@testable import Tempered

/// **Unsaved Changes**, the model the shell's bar reads: which subsystems the
/// keyboard says are ahead of their NVS, and what Save and Discard do about it.
///
/// Driven through a `ScriptedTransport` so the conversation is the test's: every
/// reply and every unsolicited notification is pushed by hand, nothing sleeps for a
/// device, and "the keyboard announced something mid-conversation" is a line of
/// script rather than a race.
///
/// The rules these pin, in the spec's terms:
///
/// - the indicator moves on the keyboard's `unsaved_changes_status_changed` and on
///   nothing else — a write this client made is not evidence of anything;
/// - `save_changes` returning is not the indicator clearing, so a device that
///   answers and never announces leaves it standing;
/// - a subsystem's flag is its own: a unsaved keymap says nothing about the combos;
/// - Discard names the subsystems it drops and moves `discardGeneration`, which is
///   the signal that the undo history must not outlive what it described.
@MainActor
final class UnsavedChangesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A live client with its lock gate open, plus the changes model reading that
    /// client's notification stream — the pair `EditorSession` builds for a session.
    private struct Peer {
        let transport: ScriptedTransport
        let client: StudioClient
        let changes: UnsavedChanges
    }

    private func makePeer() async throws -> Peer {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())
        let changes = UnsavedChanges()
        changes.observe(await client.notifications())

        // `save_changes` and `discard_changes` are writes, and the client fails
        // closed on those until the keyboard has said it is unlocked. Frame 0 is
        // therefore the lock query, and every later frame index is the test's own.
        let query = Task { try await client.getLockState() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        try await transport.send(
            .lockState(requestID: try XCTUnwrap(sentID), state: .zmkStudioCoreLockStateUnlocked)
        )
        _ = try await query.value

        return Peer(transport: transport, client: client, changes: changes)
    }

    /// The `request_id` of the frame the client wrote at `index`.
    private func requestID(_ index: Int, of peer: Peer) async throws -> UInt32 {
        let id = await peer.transport.requestID(at: index)
        return try XCTUnwrap(id)
    }

    /// Every change operation the client wrote, in order, as the wire spells it —
    /// `keymap.save_changes`, `combos.discard_changes` and so on. The lock query is
    /// not one, so it never appears: the list is exactly what Save and Discard asked
    /// for.
    private func changeOperations(_ peer: Peer) async -> [String] {
        let requests = await peer.transport.requests
        return requests.compactMap { request in
            switch request.subsystem {
            case .keymap(let keymap):
                return switch keymap.requestType {
                case .checkUnsavedChanges?: "keymap.check_unsaved_changes"
                case .saveChanges?: "keymap.save_changes"
                case .discardChanges?: "keymap.discard_changes"
                default: nil
                }
            case .combos(let combos):
                return switch combos.requestType {
                case .checkUnsavedChanges?: "combos.check_unsaved_changes"
                case .saveChanges?: "combos.save_changes"
                case .discardChanges?: "combos.discard_changes"
                default: nil
                }
            case .behaviors(let behaviors):
                return switch behaviors.requestType {
                case .checkUnsavedChanges?: "behaviors.check_unsaved_changes"
                case .saveChanges?: "behaviors.save_changes"
                case .discardChanges?: "behaviors.discard_changes"
                default: nil
                }
            case .core, nil:
                return nil
            }
        }
    }

    // MARK: - Criterion 1: the notification, not local guesswork

    func testAnUnsavedChangesNotificationBetweenRequestAndReplyFlipsTheIndicator() async throws {
        let peer = try await makePeer()
        XCTAssertTrue(peer.changes.isClean, "a fresh session has announced nothing")

        // A request whose reply is due, and an unsolicited notification that lands
        // between them — the firmware's normal behaviour, not an edge case.
        let client = peer.client
        let pending = Task { try await client.getDeviceInfo() }
        await peer.transport.waitForWrites(2)
        try await peer.transport.send(.unsavedChangesNotification(.keymap, hasUnsavedChanges: true))
        try await peer.transport.send(
            .deviceInfo(requestID: try await requestID(1, of: peer), name: "Temper", serial: [])
        )

        let info = try await pending.value
        XCTAssertEqual(info.name, "Temper", "the reply still reached the request it belonged to")
        await expectEventually("the keymap's unsaved changes to be announced") {
            peer.changes.hasUnsavedChanges(.keymap)
        }
        XCTAssertEqual(
            peer.changes.unsavedSubsystems, [.keymap],
            "the notification is the whole cause: the client wrote nothing and edited nothing"
        )
    }

    func testARepeatedAnnouncementChangesNothing() async throws {
        let peer = try await makePeer()
        peer.changes.apply(.unsavedChangesChanged(.combos, hasUnsavedChanges: true))
        peer.changes.apply(.unsavedChangesChanged(.combos, hasUnsavedChanges: true))

        XCTAssertEqual(peer.changes.unsavedSubsystems, [.combos], "a repeat is not a second subsystem")
        XCTAssertEqual(peer.changes.unsavedSubsystems.count, 1)
    }

    // MARK: - Per-subsystem composition

    func testDirtinessIsTrackedPerSubsystem() async throws {
        let peer = try await makePeer()

        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))
        peer.changes.apply(.unsavedChangesChanged(.combos, hasUnsavedChanges: true))
        peer.changes.apply(.unsavedChangesChanged(.behaviors, hasUnsavedChanges: false))

        XCTAssertEqual(peer.changes.unsavedSubsystems, [.keymap, .combos])
        XCTAssertEqual(peer.changes.summary, "the keymap and combos")
        XCTAssertEqual(peer.changes.indicatorSummary, "Unsaved changes: the keymap and combos")

        // Clearing one leaves the other exactly where it was: the keymap's flag is
        // not the combos' flag, which is why a single boolean could not carry this.
        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: false))
        XCTAssertEqual(peer.changes.unsavedSubsystems, [.combos])
        XCTAssertFalse(peer.changes.isClean)

        // And the last one to clear is what takes the bar off the screen.
        peer.changes.apply(.unsavedChangesChanged(.combos, hasUnsavedChanges: false))
        XCTAssertTrue(peer.changes.isClean)
        XCTAssertEqual(peer.changes.indicatorSummary, "No unsaved changes")
    }

    func testAllThreeSubsystemsReadAsOneSentence() async throws {
        let peer = try await makePeer()
        for subsystem in StudioSubsystem.allCases {
            peer.changes.apply(.unsavedChangesChanged(subsystem, hasUnsavedChanges: true))
        }

        XCTAssertEqual(peer.changes.summary, "the keymap, combos and runtime behaviours")
        XCTAssertEqual(
            StudioSubsystem.sentence(for: StudioSubsystem.allCases),
            "the keymap, combos and runtime behaviours"
        )
        XCTAssertEqual(StudioSubsystem.sentence(for: []), "nothing")
    }

    // MARK: - Criterion 2: save persists, and the indicator clears on the notification

    func testSaveAsksEveryDirtySubsystemAndClearsOnlyOnTheNotification() async throws {
        let peer = try await makePeer()
        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))
        peer.changes.apply(.unsavedChangesChanged(.combos, hasUnsavedChanges: true))

        let changes = peer.changes
        let client = peer.client
        let saving = Task { await changes.save(using: client) }
        await peer.transport.waitForWrites(2)

        // One unsaved subsystem at a time: the walk waits for each reply before it
        // asks the next, so the operations are a sequence rather than a burst.
        var operations = await changeOperations(peer)
        XCTAssertEqual(
            operations, ["keymap.save_changes"],
            "Save starts with the unsaved subsystems and only them"
        )
        XCTAssertTrue(changes.isSaving, "a save on the wire is visible")

        try await peer.transport.send(
            .keymapSaveChanges(requestID: try await requestID(1, of: peer), ok: true)
        )
        await peer.transport.waitForWrites(3)
        operations = await changeOperations(peer)
        XCTAssertEqual(operations, ["keymap.save_changes", "combos.save_changes"])

        // Both replies land. The keyboard has written NVS — and has not said so, so
        // the indicator must not move.
        try await peer.transport.send(
            .combosSaveChanges(requestID: try await requestID(2, of: peer), ok: true)
        )
        await saving.value

        XCTAssertFalse(changes.isSaving)
        XCTAssertNil(changes.failure)
        XCTAssertEqual(
            changes.unsavedSubsystems, [.keymap, .combos],
            "a save reply is not the acknowledgement: only the notification clears the indicator"
        )

        // The acknowledgement, one subsystem at a time.
        try await peer.transport.send(.unsavedChangesNotification(.keymap, hasUnsavedChanges: false))
        await expectEventually("the keymap to be announced clean") { !changes.hasUnsavedChanges(.keymap) }
        XCTAssertEqual(changes.unsavedSubsystems, [.combos])

        try await peer.transport.send(.unsavedChangesNotification(.combos, hasUnsavedChanges: false))
        await expectEventually("the combos to be announced clean") { changes.isClean }
    }

    func testAStuckDeviceThatNeverAnnouncesLeavesTheIndicatorStanding() async throws {
        let peer = try await makePeer()
        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))

        let changes = peer.changes
        let client = peer.client
        let saving = Task { await changes.save(using: client) }
        await peer.transport.waitForWrites(2)
        try await peer.transport.send(
            .keymapSaveChanges(requestID: try await requestID(1, of: peer), ok: true)
        )
        await saving.value

        // The save was accepted and nothing was announced. The indicator stays: the
        // keyboard has not said its RAM and NVS agree, and the app does not decide
        // that for it.
        XCTAssertFalse(changes.isSaving)
        XCTAssertNil(changes.failure, "the save itself was accepted")
        XCTAssertTrue(changes.hasUnsavedChanges(.keymap), "silence is not a confirmation")
    }

    func testARefusedSaveNamesTheReasonAndLeavesTheChangesUnsaved() async throws {
        let peer = try await makePeer()
        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))

        let changes = peer.changes
        let client = peer.client
        let saving = Task { await changes.save(using: client) }
        await peer.transport.waitForWrites(2)
        try await peer.transport.send(
            .keymapSaveChanges(requestID: try await requestID(1, of: peer), refusal: .saveChangesErrNoSpace)
        )
        await saving.value

        let failure = try XCTUnwrap(changes.failure, "a refused save is reported, not swallowed")
        XCTAssertTrue(failure.contains("full"), "NO_SPACE is about storage, in the user's terms: \(failure)")
        XCTAssertTrue(failure.contains("the keymap"), "and it says which subsystem: \(failure)")
        XCTAssertTrue(changes.hasUnsavedChanges(.keymap))
        XCTAssertFalse(changes.isSaving)

        // A refusal stops the walk: the combos are not attempted after a NO_SPACE.
        let operations = await changeOperations(peer)
        XCTAssertEqual(operations, ["keymap.save_changes"])
    }

    // MARK: - Criterion 3: discard names what it drops

    func testTheDiscardWarningNamesTheSubsystemsItDrops() async throws {
        let peer = try await makePeer()
        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))
        peer.changes.apply(.unsavedChangesChanged(.behaviors, hasUnsavedChanges: true))

        let warning = peer.changes.discardWarning
        XCTAssertTrue(warning.contains("the keymap and runtime behaviours"), "it names what it drops: \(warning)")
        XCTAssertTrue(warning.contains("NVS"), "and says where the state comes back from: \(warning)")
        XCTAssertTrue(warning.contains("undo"), "and that the undo history goes with it: \(warning)")
        XCTAssertFalse(
            warning.contains("combos"),
            "a subsystem the keyboard did not report unsaved is not named: \(warning)"
        )
    }

    func testDiscardAsksEveryDirtySubsystemAndMovesTheDiscardGeneration() async throws {
        let peer = try await makePeer()
        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))
        peer.changes.apply(.unsavedChangesChanged(.behaviors, hasUnsavedChanges: true))
        let generation = peer.changes.discardGeneration

        let changes = peer.changes
        let client = peer.client
        let discarding = Task { await changes.discard(using: client) }
        await peer.transport.waitForWrites(2)

        var operations = await changeOperations(peer)
        XCTAssertEqual(
            operations, ["keymap.discard_changes"],
            "Discard reloads the unsaved subsystems and only them, one at a time"
        )
        XCTAssertTrue(changes.isDiscarding)

        try await peer.transport.send(.keymapDiscarded(requestID: try await requestID(1, of: peer)))
        await peer.transport.waitForWrites(3)
        operations = await changeOperations(peer)
        XCTAssertEqual(operations, ["keymap.discard_changes", "behaviors.discard_changes"])

        try await peer.transport.send(.behaviorsDiscarded(requestID: try await requestID(2, of: peer)))
        await discarding.value

        XCTAssertFalse(changes.isDiscarding)
        XCTAssertNil(changes.failure)
        XCTAssertEqual(
            changes.discardGeneration, generation + 1,
            "the generation moves as soon as the discard lands, so the undo history cannot outlive it"
        )

        // The flags still wait for the keyboard: a discard that was not announced
        // leaves the indicator standing, exactly as a save does.
        XCTAssertEqual(changes.unsavedSubsystems, [.keymap, .behaviors])

        try await peer.transport.send(.unsavedChangesNotification(.keymap, hasUnsavedChanges: false))
        try await peer.transport.send(.unsavedChangesNotification(.behaviors, hasUnsavedChanges: false))
        await expectEventually("the keyboard to announce both subsystems clean") { changes.isClean }
    }

    func testAFailedDiscardDoesNotMoveTheDiscardGeneration() async throws {
        let peer = try await makePeer()
        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))

        let changes = peer.changes
        let client = peer.client
        let discarding = Task { await changes.discard(using: client) }
        await peer.transport.waitForWrites(2)
        // A reply the protocol does not have: the firmware's `discard_changes`
        // cannot answer `false`, so a false reply means nobody discarded anything.
        try await peer.transport.send(
            .keymapDiscardReply(requestID: try await requestID(1, of: peer), discarded: false)
        )
        await discarding.value

        let failure = try XCTUnwrap(changes.failure, "a discard that did not happen is reported")
        XCTAssertTrue(failure.contains("the keymap"), "\(failure)")
        XCTAssertEqual(
            changes.discardGeneration, 0,
            "nothing was discarded, so nothing the history described went away"
        )
        XCTAssertTrue(changes.hasUnsavedChanges(.keymap))
    }

    // MARK: - Nothing to do, nothing sent

    func testSaveAndDiscardOnACleanKeyboardWriteNothing() async throws {
        let peer = try await makePeer()
        let changes = peer.changes
        let client = peer.client

        await changes.save(using: client)
        await changes.discard(using: client)

        let operations = await changeOperations(peer)
        XCTAssertTrue(operations.isEmpty, "a keyboard with nothing unsaved is not asked to save or discard anything")
        XCTAssertEqual(changes.discardGeneration, 0)
        XCTAssertNil(changes.failure)
    }

    // MARK: - Criterion 5: a notification mid-conversation never corrupts the request

    func testNotificationsAroundASaveReplyLeaveTheSaveIntact() async throws {
        let peer = try await makePeer()
        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))
        peer.changes.apply(.unsavedChangesChanged(.combos, hasUnsavedChanges: true))

        let changes = peer.changes
        let client = peer.client
        let saving = Task { await changes.save(using: client) }
        await peer.transport.waitForWrites(2)

        // Three notifications between the keymap save's request and its reply,
        // including one that clears a *different* subsystem — the pump's job is to
        // deliver them without touching correlation.
        try await peer.transport.send(.unsavedChangesNotification(.behaviors, hasUnsavedChanges: true))
        try await peer.transport.send(.unsavedChangesNotification(.keymap, hasUnsavedChanges: false))
        try await peer.transport.send(.lockStateNotification(.zmkStudioCoreLockStateUnlocked))
        try await peer.transport.send(
            .keymapSaveChanges(requestID: try await requestID(1, of: peer), ok: true)
        )
        await peer.transport.waitForWrites(3)
        try await peer.transport.send(
            .combosSaveChanges(requestID: try await requestID(2, of: peer), ok: true)
        )
        await saving.value

        XCTAssertNil(changes.failure, "the save's replies reached their own requests")
        XCTAssertFalse(changes.isSaving)
        await expectEventually("the mid-conversation announcements to be applied") {
            changes.unsavedSubsystems == [.combos, .behaviors]
        }
    }

    // MARK: - Reset

    func testResetForgetsEverythingForTheNextSession() async throws {
        let peer = try await makePeer()
        peer.changes.apply(.unsavedChangesChanged(.keymap, hasUnsavedChanges: true))

        peer.changes.reset()

        XCTAssertTrue(peer.changes.isClean, "a later session is a different keyboard state")
        XCTAssertNil(peer.changes.failure)
        XCTAssertFalse(peer.changes.isBusy)
    }
}

// MARK: - What the scripted keyboard answers

private extension Zmk_Studio_Response {
    static func keymapSaveChanges(requestID: UInt32, ok: Bool) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.keymap = .with { $0.saveChanges = .with { $0.ok = ok } }
            }
        }
    }

    static func keymapSaveChanges(
        requestID: UInt32,
        refusal: Zmk_Keymap_SaveChangesErrorCode
    ) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.keymap = .with { $0.saveChanges = .with { $0.err = refusal } }
            }
        }
    }

    static func combosSaveChanges(requestID: UInt32, ok: Bool) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.combos = .with { $0.saveChanges = .with { $0.ok = ok } }
            }
        }
    }

    static func behaviorsSaveChanges(requestID: UInt32, ok: Bool) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.behaviors = .with { $0.saveChanges = .with { $0.ok = ok } }
            }
        }
    }

    static func keymapDiscardReply(requestID: UInt32, discarded: Bool) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.keymap = .with { $0.discardChanges = discarded }
            }
        }
    }

    static func keymapDiscarded(requestID: UInt32) -> Self {
        keymapDiscardReply(requestID: requestID, discarded: true)
    }

    static func combosDiscarded(requestID: UInt32) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.combos = .with { $0.discardChanges = true }
            }
        }
    }

    static func behaviorsDiscarded(requestID: UInt32) -> Self {
        .with {
            $0.requestResponse = .with {
                $0.requestID = requestID
                $0.behaviors = .with { $0.discardChanges = true }
            }
        }
    }
}
