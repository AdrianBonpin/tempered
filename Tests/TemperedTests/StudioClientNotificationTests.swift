import XCTest
@testable import Tempered

/// Proves the notification pump (spec seam 2): unsolicited frames that arrive
/// between a request and its reply are dispatched as typed notifications and
/// never disturb correlation.
final class StudioClientNotificationTests: XCTestCase {
    func testAnUnsavedChangesNotificationBetweenRequestAndResponseIsPumpedWithoutBreakingCorrelation() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())
        let notifications = await client.notifications()

        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        let requestID = try XCTUnwrap(sentID)

        // Unsolicited frames land mid-conversation — that is the firmware's
        // normal behaviour, not an edge case.
        try await transport.send(.unsavedChangesNotification(.combos, hasUnsavedChanges: true))
        try await transport.send(.lockStateNotification(.zmkStudioCoreLockStateUnlocked))
        try await transport.send(.deviceInfo(requestID: requestID, name: "Temper", serial: []))

        let info = try await pending.value
        XCTAssertEqual(info.name, "Temper", "a notification between request and reply must not steal the reply")

        var iterator = notifications.makeAsyncIterator()
        let first = await iterator.next()
        let second = await iterator.next()
        XCTAssertEqual(first, .unsavedChangesChanged(.combos, hasUnsavedChanges: true))
        XCTAssertEqual(second, .lockStateChanged(.unlocked))
    }

    func testUnsavedChangesFromEachSubsystemIsReportedWithItsSubsystem() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())
        let notifications = await client.notifications()

        // Starting a request is what starts the pump; the reply is irrelevant
        // here, only the three notifications between write and reply matter.
        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)

        try await transport.send(.unsavedChangesNotification(.keymap, hasUnsavedChanges: false))
        try await transport.send(.unsavedChangesNotification(.behaviors, hasUnsavedChanges: true))
        try await transport.send(.unsavedChangesNotification(.combos, hasUnsavedChanges: false))

        var iterator = notifications.makeAsyncIterator()
        var received: [StudioNotification] = []
        for _ in 0..<3 {
            let next = await iterator.next()
            received.append(try XCTUnwrap(next))
        }
        XCTAssertEqual(received, [
            .unsavedChangesChanged(.keymap, hasUnsavedChanges: false),
            .unsavedChangesChanged(.behaviors, hasUnsavedChanges: true),
            .unsavedChangesChanged(.combos, hasUnsavedChanges: false),
        ])

        // Leave the request unanswered: a stalled reply is the timeout tests'
        // business, and the pending task is cancelled with the test.
        pending.cancel()
    }

    func testALockStateNotificationFlipsTheRememberedLockState() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        // The session starts knowing nothing.
        let unknown = await client.currentLockState()
        XCTAssertNil(unknown)

        // The notification stream doubles as the pump's barrier: once a lock
        // event has been delivered, the state it carried has been applied.
        let notifications = await client.notifications()
        var iterator = notifications.makeAsyncIterator()

        let query = Task { try await client.getLockState() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        try await transport.send(.lockState(requestID: try XCTUnwrap(sentID), state: .zmkStudioCoreLockStateUnlocked))
        let queried = try await query.value
        XCTAssertEqual(queried, .unlocked)
        let fromQuery = await iterator.next()
        XCTAssertEqual(fromQuery, .lockStateChanged(.unlocked), "a lock query change is published too")

        // The user does the lock gesture on the keyboard; no request was made.
        try await transport.send(.lockStateNotification(.zmkStudioCoreLockStateLocked))
        let fromNotification = await iterator.next()
        XCTAssertEqual(fromNotification, .lockStateChanged(.locked))
        let locked = await client.currentLockState()
        XCTAssertEqual(locked, .locked)

        // …and unlocks it again.
        try await transport.send(.lockStateNotification(.zmkStudioCoreLockStateUnlocked))
        let unlockedNotification = await iterator.next()
        XCTAssertEqual(unlockedNotification, .lockStateChanged(.unlocked))
        let unlocked = await client.currentLockState()
        XCTAssertEqual(unlocked, .unlocked)
    }

    func testLockStateUpdatesStartWithTheCurrentValueAndThenReportChanges() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let query = Task { try await client.getLockState() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        try await transport.send(.lockState(requestID: try XCTUnwrap(sentID), state: .zmkStudioCoreLockStateLocked))
        _ = try await query.value

        // A subscriber joining now learns the current state immediately, then
        // every change after that.
        let updates = await client.lockStateUpdates()
        var iterator = updates.makeAsyncIterator()
        let current = await iterator.next()
        XCTAssertEqual(current, .locked)

        try await transport.send(.lockStateNotification(.zmkStudioCoreLockStateUnlocked))
        let changed = await iterator.next()
        XCTAssertEqual(changed, .unlocked)
    }
}
