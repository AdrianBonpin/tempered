import XCTest
@testable import Tempered

/// The chunking arithmetic: writes never exceed `ATT_MTU − 3`, and a Frame split
/// across writes reassembles byte for byte.
///
/// This is the transport-level half of acceptance criterion 3. It is arithmetic,
/// so it is proven here rather than against a radio — the radio's only job is to
/// report its MTU, and everything after that is these functions.
final class BLEChunkingTests: XCTestCase {
    // MARK: - The ATT numbers

    func testAWriteCarriesThreeBytesLessThanTheNegotiatedMTU() {
        // ATT write: opcode + attribute handle, then the value.
        XCTAssertEqual(ATTMaximumTransmissionUnit.writePayloadSize(mtu: 23), 20)
        XCTAssertEqual(ATTMaximumTransmissionUnit.writePayloadSize(mtu: 64), 61)
        XCTAssertEqual(ATTMaximumTransmissionUnit.writePayloadSize(mtu: 185), 182)
        XCTAssertEqual(ATTMaximumTransmissionUnit.writePayloadSize(mtu: 247), 244)
        XCTAssertEqual(ATTMaximumTransmissionUnit.writePayloadSize(mtu: 512), 509)
    }

    func testTheSpecFloorIsTwentyBytesOfWritePayload() {
        // The BLE spec's minimum ATT_MTU is 23, which is the number to fall back
        // on when the OS will not say what was negotiated.
        XCTAssertEqual(ATTMaximumTransmissionUnit.minimum, 23)
        XCTAssertEqual(ATTMaximumTransmissionUnit.writeOverhead, 3)
        XCTAssertEqual(ATTMaximumTransmissionUnit.defaultWritePayloadSize, 20)
        XCTAssertEqual(
            ATTMaximumTransmissionUnit.writePayloadSize(mtu: ATTMaximumTransmissionUnit.minimum),
            ATTMaximumTransmissionUnit.defaultWritePayloadSize
        )
    }

    func testAnMTUBelowTheSpecFloorStillMakesProgress() {
        // A nonsense MTU must not produce a zero-length limit, which would be an
        // infinite loop inside the chunker. The chunker refuses 0 outright; this
        // clamp means it never has to.
        XCTAssertEqual(ATTMaximumTransmissionUnit.writePayloadSize(mtu: 0), 1)
        XCTAssertEqual(ATTMaximumTransmissionUnit.writePayloadSize(mtu: 1), 1)
        XCTAssertEqual(ATTMaximumTransmissionUnit.writePayloadSize(mtu: 4), 1)
    }

    // MARK: - Splitting a Frame

    func testAFrameThatFitsInOneWriteIsOneWrite() throws {
        let frame = Array("small frame".utf8)
        let chunks = try BLEChunking.chunks(of: frame, writePayloadSize: 20)
        XCTAssertEqual(chunks, [frame])
    }

    func testAFrameExactlyTheWriteLimitIsStillOneWrite() throws {
        let frame = Array(repeating: UInt8(0x42), count: 20)
        let chunks = try BLEChunking.chunks(of: frame, writePayloadSize: 20)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks.first?.count, 20)
    }

    func testAFrameLargerThanTheMTUIsSplitWithoutLosingAByte() throws {
        // 45 bytes at the spec floor: 20 + 20 + 5.
        let frame = (0..<45).map { UInt8($0 % 0xAB) }
        let chunks = try BLEChunking.chunks(of: frame, writePayloadSize: 20)

        XCTAssertEqual(chunks.map(\.count), [20, 20, 5])
        XCTAssertEqual(chunks.flatMap { $0 }, frame, "the split must be lossless and in order")
    }

    func testAFrameThatIsAnExactMultipleOfTheLimitProducesNoEmptyTrailingWrite() throws {
        // 40 bytes at 20: exactly two writes, and no third write carrying nothing.
        let frame = (0..<40).map { UInt8($0) }
        let chunks = try BLEChunking.chunks(of: frame, writePayloadSize: 20)

        XCTAssertEqual(chunks.count, 2)
        XCTAssertEqual(chunks.map(\.count), [20, 20])
        XCTAssertEqual(chunks.flatMap { $0 }, frame)
    }

    func testOneByteOverTheLimitIsTwoWrites() throws {
        let frame = (0..<21).map { UInt8($0) }
        let chunks = try BLEChunking.chunks(of: frame, writePayloadSize: 20)
        XCTAssertEqual(chunks.map(\.count), [20, 1])
        XCTAssertEqual(chunks.flatMap { $0 }, frame)
    }

    /// The property that matters: at any MTU, no write is over the limit and the
    /// writes add up to the Frame.
    func testEveryChunkIsWithinTheLimitAtSeveralMTUs() throws {
        let frame = (0..<700).map { UInt8(truncatingIfNeeded: $0 &* 7) }

        for mtu in [23, 32, 64, 185, 247, 512] {
            let limit = ATTMaximumTransmissionUnit.writePayloadSize(mtu: mtu)
            let chunks = try BLEChunking.chunks(of: frame, writePayloadSize: limit)

            XCTAssertEqual(chunks.flatMap { $0 }, frame, "MTU \(mtu): the split changed the bytes")
            XCTAssertTrue(
                chunks.allSatisfy { $0.count <= limit },
                "MTU \(mtu): a write carried more than ATT_MTU − 3"
            )
            XCTAssertTrue(
                chunks.dropLast().allSatisfy { $0.count == limit },
                "MTU \(mtu): every write but the last should be full"
            )
            XCTAssertEqual(
                chunks.count,
                BLEChunking.chunkCount(forFrameBytes: frame.count, writePayloadSize: limit),
                "MTU \(mtu): the count disagrees with the split"
            )
        }
    }

    func testAnEmptyFrameIsNoWritesRatherThanOneEmptyWrite() throws {
        XCTAssertEqual(try BLEChunking.chunks(of: [], writePayloadSize: 20), [])
    }

    func testAWriteLimitThatCannotCarryAnythingIsRefused() {
        XCTAssertThrowsError(try BLEChunking.chunks(of: [1, 2, 3], writePayloadSize: 0)) { error in
            XCTAssertEqual(error as? BLEChunking.Failure, .unusableWritePayloadSize(0))
        }
        XCTAssertThrowsError(try BLEChunking.chunks(of: [1, 2, 3], writePayloadSize: -1)) { error in
            XCTAssertEqual(error as? BLEChunking.Failure, .unusableWritePayloadSize(-1))
        }
        XCTAssertNil(BLEChunking.chunkCount(forFrameBytes: 10, writePayloadSize: 0))
    }

    func testTheChunkCountMatchesTheSplitForEverySizeAcrossTwoLimits() throws {
        for limit in [1, 7, 20, 244] {
            for byteCount in [0, 1, limit - 1, limit, limit + 1, limit * 3, limit * 3 + 1] {
                guard byteCount >= 0 else { continue }
                let frame = Array(repeating: UInt8(0xAB), count: byteCount)
                let chunks = try BLEChunking.chunks(of: frame, writePayloadSize: limit)
                XCTAssertEqual(
                    chunks.count,
                    BLEChunking.chunkCount(forFrameBytes: byteCount, writePayloadSize: limit),
                    "limit \(limit), bytes \(byteCount)"
                )
                XCTAssertEqual(chunks.flatMap { $0 }.count, byteCount)
            }
        }
    }

    /// A real Frame, encoded by the codec, chunked at the spec floor: the transport
    /// splits what the codec produced, and nothing about framing is redone.
    func testARealEncodedFrameSurvivesTheSplitAtTheSpecFloor() throws {
        let payload = Array(0..<60).map { UInt8($0 % 0xAD) }
        let frame = FrameCodec.encode(payload)
        XCTAssertGreaterThan(frame.count, ATTMaximumTransmissionUnit.defaultWritePayloadSize)

        let chunks = try BLEChunking.chunks(
            of: frame,
            writePayloadSize: ATTMaximumTransmissionUnit.defaultWritePayloadSize
        )
        XCTAssertEqual(chunks.flatMap { $0 }, frame)

        // Reassembled on the other side, the codec decodes exactly one payload:
        // three writes, one frame.
        XCTAssertEqual(try FrameCodec.decode(chunks.flatMap { $0 }), [payload])
    }
}
