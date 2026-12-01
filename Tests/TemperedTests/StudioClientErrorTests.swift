import XCTest
@testable import Tempered

/// Proves the wire's error conditions become distinct Swift cases, not strings
/// (ticket 05, criterion 4), and that a reply of the wrong shape is its own
/// failure rather than a silent success.
final class StudioClientErrorTests: XCTestCase {
    func testEveryMetaErrorConditionMapsToItsOwnTypedCase() async throws {
        let expectations: [(Zmk_Meta_ErrorConditions, StudioError)] = [
            (.generic, .generic),
            (.unlockRequired, .unlockRequired),
            (.rpcNotFound, .rpcNotFound),
            (.msgDecodeFailed, .messageDecodeFailed),
            (.msgEncodeFailed, .messageEncodeFailed),
        ]

        for (condition, expected) in expectations {
            // A fresh session per condition: UNLOCK_REQUIRED also changes state,
            // and one condition must not colour the next.
            let transport = ScriptedTransport()
            let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

            let pending = Task { try await client.getDeviceInfo() }
            await transport.waitForWrites(1)
            let sentID = await transport.requestID(at: 0)
            try await transport.send(.metaError(requestID: try XCTUnwrap(sentID), condition: condition))

            do {
                _ = try await pending.value
                XCTFail("expected \(expected) for \(condition), got a reply")
            } catch {
                XCTAssertEqual(error as? StudioError, expected, "for \(condition)")
            }
        }
    }

    func testAnErrorConditionThisClientDoesNotKnowKeepsItsCode() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        // 42 is not in meta.proto: a newer firmware's condition. It must round
        // trip as a distinct case, not collapse into GENERIC.
        try await transport.send(.metaError(requestID: try XCTUnwrap(sentID), condition: .UNRECOGNIZED(42)))

        do {
            _ = try await pending.value
            XCTFail("an unknown condition must throw")
        } catch {
            XCTAssertEqual(error as? StudioError, .unrecognisedErrorCondition(code: 42))
        }
    }

    func testANoResponseReplyIsASuccessWithNoPayload() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        // `core.lock` is answered with no_response: the request did its job and
        // carries no data. That is not an error.
        let pending = Task { try await client.request(.with { $0.core = .with { $0.lock = true } }) }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        try await transport.send(.noResponse(requestID: try XCTUnwrap(sentID)))

        let reply = try await pending.value
        XCTAssertNil(reply.metaError)
        guard case .meta(let meta) = reply.subsystem else {
            return XCTFail("expected a meta.no_response reply, got \(String(describing: reply.subsystem))")
        }
        XCTAssertEqual(meta.responseType, .noResponse(true))
    }

    func testAConvenienceCallRejectsAReplyOfTheWrongShape() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        // A reply for the right id, but for the wrong request: `get_lock_state`.
        try await transport.send(
            .lockState(requestID: try XCTUnwrap(sentID), state: .zmkStudioCoreLockStateUnlocked)
        )

        do {
            _ = try await pending.value
            XCTFail("a get_lock_state reply cannot answer get_device_info")
        } catch {
            XCTAssertEqual(error as? StudioError, .unexpectedResponse)
        }
    }

    func testAnUnparseableFrameIsSurvivedRatherThanCrashing() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)

        // Garbage bytes in a well-formed frame, then the real reply: the pump
        // must survive a malformed payload and keep the session alive.
        await transport.send(payload: [0xFF, 0xFF, 0xFF])
        try await transport.send(.deviceInfo(requestID: try XCTUnwrap(sentID), name: "Temper", serial: []))

        let info = try await pending.value
        XCTAssertEqual(info.name, "Temper")
    }
}
