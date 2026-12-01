import XCTest
@testable import Tempered

/// Proves lock-gated editing at the client layer (spec: "no write is offered
/// while locked") and that `UNLOCK_REQUIRED` is a typed failure distinct from
/// every other error.
///
/// The gate is checked before a frame exists, so these tests assert on
/// `writtenFrames`, not only on the thrown error: a refusal that still put a
/// write on the wire would pass a thrown-error assertion and fail the user.
final class StudioClientLockTests: XCTestCase {
    /// The smallest genuine write: `core.reset_settings` changes the keyboard's
    /// persistent configuration.
    private var aWrite: Zmk_Studio_Request {
        .with { $0.core = .with { $0.resetSettings = true } }
    }

    func testAWriteBeforeTheLockStateIsKnownIsRefusedWithoutWriting() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        do {
            _ = try await client.request(aWrite)
            XCTFail("a write must fail closed while the lock state is unknown")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }

        let written = await transport.writtenFrames
        XCTAssertTrue(written.isEmpty, "no frame may reach the transport for a refused write")
    }

    func testAWriteWhileLockedIsRefusedBeforeItReachesTheTransport() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())
        try await seedLockState(.locked, on: client, over: transport)

        do {
            _ = try await client.request(aWrite)
            XCTFail("a write must be refused while locked")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }

        let written = await transport.writtenFrames
        XCTAssertEqual(written.count, 1, "only the lock query may have been written")
    }

    func testAWriteIsAllowedOnceTheKeyboardSaysUnlocked() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())
        try await seedLockState(.unlocked, on: client, over: transport)

        let write = aWrite
        let pending = Task { try await client.request(write) }
        await transport.waitForWrites(2)
        let sentID = await transport.requestID(at: 1)
        try await transport.send(.noResponse(requestID: try XCTUnwrap(sentID)))

        let reply = try await pending.value
        XCTAssertNil(reply.metaError)
        let written = await transport.writtenFrames
        XCTAssertEqual(written.count, 2, "the write is the second frame: query, then write")
    }

    func testAReadIsAllowedWhileLocked() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())
        try await seedLockState(.locked, on: client, over: transport)

        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(2)
        let sentID = await transport.requestID(at: 1)
        try await transport.send(.deviceInfo(requestID: try XCTUnwrap(sentID), name: "Temper", serial: []))

        let info = try await pending.value
        XCTAssertEqual(info.name, "Temper", "reading while locked is normal")
    }

    func testAnUnlockRequiredReplyIsATypedFailureAndLocksTheSession() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())
        try await seedLockState(.unlocked, on: client, over: transport)

        // The client believed it could write; the keyboard says otherwise.
        let write = aWrite
        let pending = Task { try await client.request(write) }
        await transport.waitForWrites(2)
        let sentID = await transport.requestID(at: 1)
        try await transport.send(
            .metaError(requestID: try XCTUnwrap(sentID), condition: .unlockRequired)
        )

        do {
            _ = try await pending.value
            XCTFail("UNLOCK_REQUIRED must throw, not return a reply")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }

        // The refusal is also the freshest lock-state evidence: the session now
        // knows it is locked, so the next write never reaches the keyboard.
        let lockState = await client.currentLockState()
        XCTAssertEqual(lockState, .locked)

        do {
            _ = try await client.request(aWrite)
            XCTFail("a write after UNLOCK_REQUIRED must be refused locally")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }
        let written = await transport.writtenFrames
        XCTAssertEqual(written.count, 2, "the local refusal must not write")
    }

    func testWritesAreStillGatedAfterTheKeyboardLocksItself() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())
        let notifications = await client.notifications()
        var iterator = notifications.makeAsyncIterator()
        try await seedLockState(.unlocked, on: client, over: transport)
        _ = await iterator.next()  // the lock query's own event

        try await transport.send(.lockStateNotification(.zmkStudioCoreLockStateLocked))
        let lockedNotification = await iterator.next()
        XCTAssertEqual(lockedNotification, .lockStateChanged(.locked))

        do {
            _ = try await client.request(aWrite)
            XCTFail("a write must be refused after the keyboard locks itself")
        } catch {
            XCTAssertEqual(error as? StudioError, .unlockRequired)
        }
        let written = await transport.writtenFrames
        XCTAssertEqual(written.count, 1)
    }

    // MARK: - Helpers

    /// Runs a real `get_lock_state` round trip so the client knows the floor it
    /// is standing on, the way a handshake would.
    private func seedLockState(
        _ state: StudioLockState,
        on client: StudioClient,
        over transport: ScriptedTransport
    ) async throws {
        let proto: Zmk_Core_LockState = switch state {
        case .locked: .zmkStudioCoreLockStateLocked
        case .unlocked: .zmkStudioCoreLockStateUnlocked
        }
        let query = Task { try await client.getLockState() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        try await transport.send(.lockState(requestID: try XCTUnwrap(sentID), state: proto))
        let reported = try await query.value
        XCTAssertEqual(reported, state)
    }
}
