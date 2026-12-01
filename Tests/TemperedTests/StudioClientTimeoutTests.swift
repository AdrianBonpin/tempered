import XCTest
@testable import Tempered

/// Proves requests never hang (ticket 05, criterion 5) and that a dead link is a
/// typed failure rather than a stuck UI.
///
/// No test sleeps: the client arms its timeout through `ManualDeadlineScheduler`
/// and the test fires it. A "stalled peer" is simply a scripted peer that never
/// answers.
final class StudioClientTimeoutTests: XCTestCase {
    private let timeout = Duration.seconds(3)

    private func makeClient(
        _ transport: ScriptedTransport,
        _ deadlines: ManualDeadlineScheduler
    ) -> StudioClient {
        StudioClient(
            transport: transport,
            deadlines: deadlines,
            configuration: .init(requestTimeout: timeout)
        )
    }

    func testAStalledPeerTimesOutIntoATypedError() async throws {
        let transport = ScriptedTransport()
        let deadlines = ManualDeadlineScheduler()
        let client = makeClient(transport, deadlines)

        let pending = Task { try await client.getDeviceInfo() }

        // The frame went out — the deadline was armed before it did — and the
        // peer says nothing at all.
        await transport.waitForWrites(1)
        XCTAssertEqual(deadlines.armedTimeouts, [timeout], "the request's timeout is the configured one")
        await deadlines.fireAll()

        do {
            _ = try await pending.value
            XCTFail("a stalled peer must throw, not hang")
        } catch {
            XCTAssertEqual(error as? StudioError, .timedOut(after: timeout))
        }
        XCTAssertEqual(deadlines.armedCount, 0, "the fired deadline is not left armed")
    }

    func testAnAnsweredRequestCancelsItsDeadline() async throws {
        let transport = ScriptedTransport()
        let deadlines = ManualDeadlineScheduler()
        let client = makeClient(transport, deadlines)

        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        try await transport.send(.deviceInfo(requestID: try XCTUnwrap(sentID), name: "Temper", serial: []))

        let info = try await pending.value
        XCTAssertEqual(info.name, "Temper")
        XCTAssertEqual(deadlines.armedCount, 0, "an answered request must not keep a deadline")
    }

    func testALateReplyAfterATimeoutIsIgnoredAndTheSessionKeepsWorking() async throws {
        let transport = ScriptedTransport()
        let deadlines = ManualDeadlineScheduler()
        let client = makeClient(transport, deadlines)

        let abandoned = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let abandonedID = await transport.requestID(at: 0)
        await deadlines.fireAll()
        do {
            _ = try await abandoned.value
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? StudioError, .timedOut(after: timeout))
        }

        // The answer finally arrives. Nobody is waiting for it, and it must not
        // be handed to the next caller.
        try await transport.send(
            .deviceInfo(requestID: try XCTUnwrap(abandonedID), name: "Late", serial: [])
        )

        let second = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(2)
        let secondID = await transport.requestID(at: 1)
        try await transport.send(
            .deviceInfo(requestID: try XCTUnwrap(secondID), name: "Next", serial: [])
        )

        let info = try await second.value
        XCTAssertEqual(info.name, "Next")
    }

    func testARequestFailsWithTransportClosedWhenItsWriteFails() async throws {
        let transport = ScriptedTransport()
        let deadlines = ManualDeadlineScheduler()
        let client = makeClient(transport, deadlines)
        await transport.failWrites(with: TransportFailure.linkIsGone)

        do {
            _ = try await client.getDeviceInfo()
            XCTFail("a request whose write fails can never be answered")
        } catch {
            XCTAssertEqual(error as? StudioError, .transportClosed)
        }
        XCTAssertEqual(deadlines.armedCount, 0, "a failed write must not leave a deadline armed")
        let state = await client.currentConnectionState()
        XCTAssertEqual(state, .disconnected(.transportFailure), "a failed write means the link is gone")
    }

    func testARequestInFlightFailsWithTransportClosedWhenTheLinkDies() async throws {
        let transport = ScriptedTransport()
        let deadlines = ManualDeadlineScheduler()
        let client = makeClient(transport, deadlines)

        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let notifications = await client.notifications()
        var iterator = notifications.makeAsyncIterator()

        await transport.disconnect(.linkLost)

        do {
            _ = try await pending.value
            XCTFail("a dead link cannot answer")
        } catch {
            XCTAssertEqual(error as? StudioError, .transportClosed)
        }

        let state = await client.currentConnectionState()
        XCTAssertEqual(state, .disconnected(.linkLost))
        XCTAssertEqual(deadlines.armedCount, 0, "the link's death cancels the request's deadline")

        // The session's streams end with the session: nothing waits forever for
        // a notification that cannot come.
        let notification = await iterator.next()
        XCTAssertNil(notification)
    }

    func testASubscriberJoiningAfterTheLinkDiedGetsAFinishedStream() async throws {
        let transport = ScriptedTransport()
        let client = makeClient(transport, ManualDeadlineScheduler())

        // A live subscriber makes the pump see the disconnection.
        let live = await client.notifications()
        var liveIterator = live.makeAsyncIterator()
        await transport.disconnect(.linkLost)
        let ended = await liveIterator.next()
        XCTAssertNil(ended)

        // Someone subscribing afterwards must be told the session is over rather
        // than waiting on a stream nobody will ever feed.
        let late = await client.notifications()
        var lateIterator = late.makeAsyncIterator()
        let element = await lateIterator.next()
        XCTAssertNil(element)
    }

    func testRequestsAfterALinkDeathAreRefusedWithoutWriting() async throws {
        let transport = ScriptedTransport()
        let deadlines = ManualDeadlineScheduler()
        let client = makeClient(transport, deadlines)

        await transport.disconnect(.transportFailure)

        // Wait until the pump has recorded the disconnection: the notification
        // stream finishes as a side effect of it.
        let notifications = await client.notifications()
        var iterator = notifications.makeAsyncIterator()
        let notification = await iterator.next()
        XCTAssertNil(notification)

        do {
            _ = try await client.getDeviceInfo()
            XCTFail("a request after the link is gone must be refused")
        } catch {
            XCTAssertEqual(error as? StudioError, .transportClosed)
        }

        let written = await transport.writtenFrames
        XCTAssertTrue(written.isEmpty)
    }
}

private enum TransportFailure: Error {
    case linkIsGone
}
