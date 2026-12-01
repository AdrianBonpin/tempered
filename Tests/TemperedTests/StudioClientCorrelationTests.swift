import XCTest
@testable import Tempered

/// Proves `request_id` correlation against scripted byte streams (spec seam 2).
///
/// The property under test is not "a reply comes back" but "each reply reaches
/// the caller that asked and no other": several requests in flight, answered out
/// of order, with stragglers and duplicates in the stream.
final class StudioClientCorrelationTests: XCTestCase {
    func testADeviceInfoRoundTripCorrelatesByRequestID() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let pending = Task { try await client.getDeviceInfo() }

        await transport.waitForWrites(1)
        let requests = await transport.requests
        let sent = try XCTUnwrap(requests.first)
        XCTAssertNotEqual(sent.requestID, 0, "0 is proto3's default and would read as an unset field")
        guard case .core(let core) = sent.subsystem,
              case .getDeviceInfo = core.requestType
        else {
            return XCTFail("expected core.get_device_info, got \(String(describing: sent.subsystem))")
        }

        try await transport.send(.deviceInfo(requestID: sent.requestID, name: "Temper", serial: [0x01, 0x02]))

        let info = try await pending.value
        XCTAssertEqual(info.name, "Temper")
        XCTAssertEqual(info.serialNumber, Data([0x01, 0x02]))
    }

    func testTwoInFlightRequestsAnsweredOutOfOrderReachTheirOwnCallers() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let first = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let second = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(2)

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertNotEqual(
            requests[0].requestID,
            requests[1].requestID,
            "two requests in flight must not share an id"
        )

        // Answer the second request first: a firmware answering from a work
        // queue need not reply in the order it was asked.
        try await transport.send(
            .deviceInfo(requestID: requests[1].requestID, name: "Second", serial: [0x02])
        )
        try await transport.send(
            .deviceInfo(requestID: requests[0].requestID, name: "First", serial: [0x01])
        )

        let firstInfo = try await first.value
        let secondInfo = try await second.value
        XCTAssertEqual(firstInfo.name, "First")
        XCTAssertEqual(firstInfo.serialNumber, Data([0x01]))
        XCTAssertEqual(secondInfo.name, "Second")
        XCTAssertEqual(secondInfo.serialNumber, Data([0x02]))
    }

    func testAReplySplitAcrossTransportChunksIsReassembled() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        let requestID = try XCTUnwrap(sentID)

        // A BLE indication delivers `ATT_MTU − 3` bytes at a time, so a frame
        // arrives in pieces at boundaries the sender knows nothing about — here
        // even inside the frame's opening bytes.
        let response = Zmk_Studio_Response.deviceInfo(requestID: requestID, name: "Temper", serial: [0x07])
        let payload: [UInt8] = try response.serializedBytes()
        let frame = FrameCodec.encode(payload)
        for byte in frame {
            await transport.send(bytes: [byte])
        }

        let info = try await pending.value
        XCTAssertEqual(info.name, "Temper")
        XCTAssertEqual(info.serialNumber, Data([0x07]))
    }

    func testAReplyForAnUnknownRequestIDIsIgnored() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let pending = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let sentID = await transport.requestID(at: 0)
        let requestID = try XCTUnwrap(sentID)

        // A reply for an id nobody asked about, then the real one.
        try await transport.send(.deviceInfo(requestID: requestID &+ 100, name: "Wrong", serial: []))
        try await transport.send(.deviceInfo(requestID: requestID, name: "Right", serial: []))

        let info = try await pending.value
        XCTAssertEqual(info.name, "Right")
    }

    func testADuplicateReplyCannotReachTheNextCaller() async throws {
        let transport = ScriptedTransport()
        let client = StudioClient(transport: transport, deadlines: ManualDeadlineScheduler())

        let first = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let firstSentID = await transport.requestID(at: 0)
        let firstID = try XCTUnwrap(firstSentID)
        try await transport.send(.deviceInfo(requestID: firstID, name: "One", serial: []))
        let firstInfo = try await first.value
        XCTAssertEqual(firstInfo.name, "One")

        // A duplicate of an answered reply, then a second request. The duplicate
        // must be dropped, not delivered to whoever happens to be waiting.
        try await transport.send(.deviceInfo(requestID: firstID, name: "Duplicate", serial: []))

        let second = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(2)
        let secondSentID = await transport.requestID(at: 1)
        let secondID = try XCTUnwrap(secondSentID)
        XCTAssertNotEqual(secondID, firstID)
        try await transport.send(.deviceInfo(requestID: secondID, name: "Two", serial: []))

        let secondInfo = try await second.value
        XCTAssertEqual(secondInfo.name, "Two")
    }
}
