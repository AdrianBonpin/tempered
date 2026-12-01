import XCTest
@testable import Tempered

/// Proves the in-process pipe that Demo Mode's Synthetic Device talks over keeps
/// the `Transport` contract: whole Frames, in order, in both directions, both
/// ends up immediately, and one close ending both streams.
final class InMemoryTransportTests: XCTestCase {
    func testBytesWrittenAtOneEndArriveAtTheOtherInBothDirections() async throws {
        let pair = InMemoryTransportPair.make()
        var deviceEvents = pair.device.events.makeAsyncIterator()
        var clientEvents = pair.client.events.makeAsyncIterator()

        // An in-process link has no handshake to complete: both ends are up
        // before a byte is written.
        let deviceState = await deviceEvents.next()
        let clientState = await clientEvents.next()
        XCTAssertEqual(deviceState, .connected)
        XCTAssertEqual(clientState, .connected)

        let request = FrameCodec.encode([0x08, 0x01])
        try await pair.client.write(request)
        let delivered = await deviceEvents.next()
        XCTAssertEqual(delivered, .bytes(request), "the client's Frame arrives at the device untouched")

        let reply = FrameCodec.encode([0x10, 0xAD])
        try await pair.device.write(reply)
        let answered = await clientEvents.next()
        XCTAssertEqual(answered, .bytes(reply), "and the device's reply arrives at the client untouched")
    }

    func testBytesWrittenBeforeThePeerReadsAreKeptInOrder() async throws {
        let pair = InMemoryTransportPair.make()

        // The device may answer before the client's pump is running.
        try await pair.device.write(FrameCodec.encode([0x01]))
        try await pair.device.write(FrameCodec.encode([0x02]))

        var clientEvents = pair.client.events.makeAsyncIterator()
        let connected = await clientEvents.next()
        XCTAssertEqual(connected, .connected)
        let first = await clientEvents.next()
        let second = await clientEvents.next()
        XCTAssertEqual(first, .bytes(FrameCodec.encode([0x01])))
        XCTAssertEqual(second, .bytes(FrameCodec.encode([0x02])))
    }

    func testOneEndClosingEndsBothStreams() async throws {
        let pair = InMemoryTransportPair.make()
        var deviceEvents = pair.device.events.makeAsyncIterator()
        var clientEvents = pair.client.events.makeAsyncIterator()
        _ = await deviceEvents.next()
        _ = await clientEvents.next()

        pair.client.disconnect(.linkLost)

        let deviceSaw = await deviceEvents.next()
        let clientSaw = await clientEvents.next()
        XCTAssertEqual(deviceSaw, .disconnected(.linkLost))
        XCTAssertEqual(clientSaw, .disconnected(.linkLost))

        let deviceEnd = await deviceEvents.next()
        let clientEnd = await clientEvents.next()
        XCTAssertNil(deviceEnd, "the stream finishes after the disconnection, so no reader waits forever")
        XCTAssertNil(clientEnd)
    }

    func testWritingToAClosedLinkThrows() async {
        let pair = InMemoryTransportPair.make()
        pair.device.disconnect()

        do {
            try await pair.client.write(FrameCodec.encode([0x01]))
            XCTFail("a closed link must not accept a Frame")
        } catch {
            XCTAssertEqual(error as? InMemoryTransportError, .linkClosed)
        }
    }
}
