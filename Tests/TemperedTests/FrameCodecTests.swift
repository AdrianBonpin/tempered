import XCTest
@testable import Tempered

/// Pins the ZMK Studio Frame envelope against golden vectors derived by hand
/// from the recovered wire grammar:
///
///     frame := SOF byte* EOF
///     byte  := ESC any | any-but-(SOF|ESC|EOF)
///     SOF = 0xAB   ESC = 0xAC   EOF = 0xAD      (no length field, no checksum)
///
/// Every expected byte sequence below is computed from that grammar in the
/// comment beside it — never captured from `FrameCodec.encode` — so an encoder
/// that stuffs the wrong byte, or forgets to stuff one, cannot validate itself.
final class FrameCodecTests: XCTestCase {
    /// A hand-derived encoding: the payload, and the bytes that payload must
    /// become on the wire.
    private struct GoldenVector {
        let name: String
        let payload: [UInt8]
        let wire: [UInt8]
    }

    private static let goldenVectors: [GoldenVector] = [
        // No payload bytes, so no stuffing: SOF EOF.
        GoldenVector(name: "empty payload", payload: [], wire: [0xAB, 0xAD]),

        // Each special byte b is written as ESC b:
        //   SOF -> AC AB   ESC -> AC AC   EOF -> AC AD
        GoldenVector(name: "payload byte SOF", payload: [0xAB], wire: [0xAB, 0xAC, 0xAB, 0xAD]),
        GoldenVector(name: "payload byte ESC", payload: [0xAC], wire: [0xAB, 0xAC, 0xAC, 0xAD]),
        GoldenVector(name: "payload byte EOF", payload: [0xAD], wire: [0xAB, 0xAC, 0xAD, 0xAD]),

        // AB AC AD  ->  AC AB | AC AC | AC AD  (6 body bytes, 8 with SOF/EOF)
        GoldenVector(
            name: "every special byte once, in a row",
            payload: [0xAB, 0xAC, 0xAD],
            wire: [0xAB, 0xAC, 0xAB, 0xAC, 0xAC, 0xAC, 0xAD, 0xAD]
        ),
        // The run reversed, to show stuffing is per byte, not positional:
        // AD AC AB  ->  AC AD | AC AC | AC AB
        GoldenVector(
            name: "every special byte once, in a row, reversed",
            payload: [0xAD, 0xAC, 0xAB],
            wire: [0xAB, 0xAC, 0xAD, 0xAC, 0xAC, 0xAC, 0xAB, 0xAD]
        ),
        // A run of escapes, which is what a split inside an ESC pair looks
        // like on the wire: AC AC | AC AC  ->  payload AC AC.
        GoldenVector(
            name: "two escaped ESC bytes in a row",
            payload: [0xAC, 0xAC],
            wire: [0xAB, 0xAC, 0xAC, 0xAC, 0xAC, 0xAD]
        ),

        // 00 01 7F FF are none of SOF/ESC/EOF, so the body equals the payload.
        GoldenVector(
            name: "payload without special bytes",
            payload: [0x00, 0x01, 0x7F, 0xFF],
            wire: [0xAB, 0x00, 0x01, 0x7F, 0xFF, 0xAD]
        ),

        // 08 2A is a protobuf varint field; the AB and AD inside it show that
        // stuffing is not a boundary concern — it applies to every byte.
        //   08 2A | AB -> AC AB | 32 02 | AD -> AC AD | 08 01
        GoldenVector(
            name: "protobuf-shaped payload with specials between ordinary bytes",
            payload: [0x08, 0x2A, 0xAB, 0x32, 0x02, 0xAD, 0x08, 0x01],
            wire: [0xAB, 0x08, 0x2A, 0xAC, 0xAB, 0x32, 0x02, 0xAC, 0xAD, 0x08, 0x01, 0xAD]
        ),
    ]

    /// The mixed vector is the interesting one for chunk boundaries: it has
    /// escaped pairs of all three kinds.
    private var mixedVector: GoldenVector {
        Self.goldenVectors.first { $0.name.hasPrefix("protobuf-shaped") }!
    }

    // MARK: - Golden vectors: payload -> bytes on the wire

    func testEmptyPayloadEncodesToABareEnvelope() {
        XCTAssertEqual(FrameCodec.encode([]), [0xAB, 0xAD])
    }

    func testPayloadWithEverySpecialByteOnceIsStuffedAtTheEncodeStep() {
        XCTAssertEqual(FrameCodec.encode([0xAB]), [0xAB, 0xAC, 0xAB, 0xAD])
        XCTAssertEqual(FrameCodec.encode([0xAC]), [0xAB, 0xAC, 0xAC, 0xAD])
        XCTAssertEqual(FrameCodec.encode([0xAD]), [0xAB, 0xAC, 0xAD, 0xAD])
    }

    func testAPayloadRunOfAllThreeSpecialBytesStuffsEveryByte() {
        XCTAssertEqual(
            FrameCodec.encode([0xAB, 0xAC, 0xAD]),
            [0xAB, 0xAC, 0xAB, 0xAC, 0xAC, 0xAC, 0xAD, 0xAD]
        )
        XCTAssertEqual(
            FrameCodec.encode([0xAD, 0xAC, 0xAB]),
            [0xAB, 0xAC, 0xAD, 0xAC, 0xAC, 0xAC, 0xAB, 0xAD]
        )
    }

    func testAPayloadWithoutSpecialBytesPassesThroughUnchanged() {
        XCTAssertEqual(
            FrameCodec.encode([0x00, 0x01, 0x7F, 0xFF]),
            [0xAB, 0x00, 0x01, 0x7F, 0xFF, 0xAD]
        )
    }

    func testGoldenVectorsDerivedFromTheGrammar() {
        XCTAssertEqual(
            FrameCodec.encode([0x08, 0x2A, 0xAB, 0x32, 0x02, 0xAD, 0x08, 0x01]),
            [0xAB, 0x08, 0x2A, 0xAC, 0xAB, 0x32, 0x02, 0xAC, 0xAD, 0x08, 0x01, 0xAD]
        )
    }

    // MARK: - Golden vectors: round trip

    func testEveryGoldenVectorEncodesToTheDocumentedBytes() {
        for vector in Self.goldenVectors {
            XCTAssertEqual(FrameCodec.encode(vector.payload), vector.wire, vector.name)
        }
    }

    func testEveryGoldenVectorDecodesBackToItsPayload() throws {
        for vector in Self.goldenVectors {
            XCTAssertEqual(
                try FrameCodec.decode(vector.wire),
                [vector.payload],
                "\(vector.name): decoding the documented wire bytes must yield the payload"
            )
        }
    }

    func testEncodeThenDecodeIsByteExactForEveryGoldenVector() throws {
        for vector in Self.goldenVectors {
            let wire = FrameCodec.encode(vector.payload)
            XCTAssertEqual(
                try FrameCodec.decode(wire),
                [vector.payload],
                "\(vector.name): a round trip through the codec must restore the payload exactly"
            )
        }
    }

    func testEverySpecialByteSurvivesEscapingInBothDirections() throws {
        // Payload bytes equal to a delimiter must come back as those bytes, not
        // as a frame boundary: ESC SOF / ESC ESC / ESC EOF are literal data.
        let payload: [UInt8] = [0xAD, 0xAC, 0xAB, 0xAD, 0xAD, 0xAC, 0xAB]
        let wire: [UInt8] = [
            0xAB,                                     // SOF
            0xAC, 0xAD, 0xAC, 0xAC, 0xAC, 0xAB,       // AD AC AB, each escaped
            0xAC, 0xAD, 0xAC, 0xAD,                   // AD AD, each escaped
            0xAC, 0xAC, 0xAC, 0xAB,                   // AC AB, each escaped
            0xAD,                                     // EOF
        ]

        XCTAssertEqual(FrameCodec.encode(payload), wire)
        XCTAssertEqual(try FrameCodec.decode(wire), [payload])
        XCTAssertEqual(try FrameCodec.decode(FrameCodec.encode(payload)), [payload])
    }

    // MARK: - Chunked delivery

    func testAFrameReassemblesAcrossChunksSplitAtEveryBoundary() {
        let vector = mixedVector
        var decodedAtLeastOnce = false

        // Every two-chunk split, including the ones that cut an ESC pair in
        // half (e.g. AB 08 2A AC | AB 32 ...).
        for split in 1..<vector.wire.count {
            var decoder = FrameDecoder()
            let first = decoder.feed(vector.wire[..<split])
            XCTAssertEqual(first, [], "split \(split): an incomplete frame must not be emitted")
            XCTAssertEqual(
                decoder.feed(vector.wire[split...]),
                [.frame(vector.payload)],
                "split \(split) must reassemble to the same payload"
            )
            decodedAtLeastOnce = true
        }
        XCTAssertTrue(decodedAtLeastOnce)
    }

    func testAFrameReassemblesAcrossThreeChunksSplitAtEveryPairOfBoundaries() {
        let vector = mixedVector

        for first in 1..<vector.wire.count {
            for second in first..<vector.wire.count {
                var decoder = FrameDecoder()
                XCTAssertEqual(decoder.feed(vector.wire[..<first]), [], "\(first)/\(second)")
                XCTAssertEqual(decoder.feed(vector.wire[first..<second]), [], "\(first)/\(second)")
                XCTAssertEqual(
                    decoder.feed(vector.wire[second...]),
                    [.frame(vector.payload)],
                    "chunks \(first)/\(second) must reassemble to the same payload"
                )
            }
        }
    }

    func testAByteAtATimeReassemblesEveryFrameInAStream() {
        // Three frames back to back, fed one byte per write.
        let payloads: [[UInt8]] = [[], [0xAB], [0xAC, 0xAD, 0x00]]
        let wire = payloads.flatMap { FrameCodec.encode($0) }

        var decoder = FrameDecoder()
        var events: [FrameDecoder.Event] = []
        for byte in wire {
            events += decoder.feed([byte])
        }
        events += decoder.finish()

        XCTAssertEqual(events, payloads.map { .frame($0) })
    }

    func testAStreamSplitAtEveryBoundaryYieldsEveryFrame() {
        // A chunk boundary can fall between frames as well as inside one.
        let payloads: [[UInt8]] = [[0x01], [0xAD, 0xAB], [0xAC]]
        let wire = payloads.flatMap { FrameCodec.encode($0) }

        for split in 1..<wire.count {
            var decoder = FrameDecoder()
            var events = decoder.feed(wire[..<split])
            events += decoder.feed(wire[split...])
            events += decoder.finish()
            XCTAssertEqual(events, payloads.map { .frame($0) }, "split \(split)")
        }
    }

    func testAnEscapePairSplitAcrossChunksStaysLiteralData() {
        // Wire is SOF ESC EOF EOF: payload [0xAD]. Cutting between ESC and EOF
        // must not let the escaped EOF end the frame early.
        let wire = FrameCodec.encode([0xAD])
        XCTAssertEqual(wire, [0xAB, 0xAC, 0xAD, 0xAD])

        var decoder = FrameDecoder()
        XCTAssertEqual(decoder.feed([0xAB, 0xAC]), [])
        XCTAssertEqual(decoder.feed(wire.dropFirst(2)), [.frame([0xAD])])
    }

    func testFinishAfterACompleteFrameReportsNothing() {
        var decoder = FrameDecoder()
        XCTAssertEqual(decoder.feed(FrameCodec.encode([0x01, 0x02])), [.frame([0x01, 0x02])])
        XCTAssertEqual(decoder.finish(), [])
    }

    func testDecodingNoBytesYieldsNoFrames() {
        var decoder = FrameDecoder()
        XCTAssertEqual(decoder.feed([]), [])
        XCTAssertEqual(decoder.finish(), [])
    }

    // MARK: - Corruption and truncation

    func testUnterminatedFrameAtEndOfStreamIsATypedError() {
        var decoder = FrameDecoder()
        XCTAssertEqual(decoder.feed([0xAB, 0x01, 0x02]), [])
        XCTAssertEqual(decoder.finish(), [.malformed(.unterminatedFrame(byteCount: 2))])
        // Fully reset: the next stream starts clean.
        XCTAssertEqual(decoder.feed(FrameCodec.encode([0x03])), [.frame([0x03])])
    }

    func testDanglingEscapeAtEndOfStreamIsATypedError() {
        // The ESC had no byte to escape — the pair was cut in half.
        var decoder = FrameDecoder()
        XCTAssertEqual(decoder.feed([0xAB, 0x01, 0xAC]), [])
        XCTAssertEqual(decoder.finish(), [.malformed(.unterminatedFrame(byteCount: 1))])
    }

    func testANewStartOfFrameAbandonsTheOpenFrameAndResynchronises() {
        // SOF 01 | SOF 02 EOF: the first frame lost its EOF.
        var decoder = FrameDecoder()
        let events = decoder.feed([0xAB, 0x01, 0xAB, 0x02, 0xAD])

        XCTAssertEqual(events, [.malformed(.unterminatedFrame(byteCount: 1)), .frame([0x02])])
    }

    func testAStrayEndOfFrameIsReportedAndTheDecoderKeepsGoing() {
        var decoder = FrameDecoder()
        let events = decoder.feed([0xAD] + FrameCodec.encode([0x01]))

        XCTAssertEqual(events, [.malformed(.strayEndOfFrame), .frame([0x01])])
    }

    func testGarbageBeforeStartOfFrameIsIgnoredAndTheNextFrameDecodes() {
        // A peer that reset mid-frame leaves noise, including a bare ESC.
        var decoder = FrameDecoder()
        let events = decoder.feed([0x00, 0xFF, 0x10, 0xAC] + FrameCodec.encode([0x01]))

        XCTAssertEqual(events, [.frame([0x01])])
    }

    func testAnOversizedFrameIsReportedOnceAndTheDecoderResynchronises() {
        let limit = FrameCodec.maximumPayloadBytes
        let oversized = Array(repeating: UInt8(0x01), count: limit + 1)

        var decoder = FrameDecoder()
        var events: [FrameDecoder.Event] = []
        events += decoder.feed(FrameCodec.encode(oversized))
        XCTAssertEqual(events, [.malformed(.frameTooLarge(limit: limit))])

        // The tail of the dropped frame is skipped; the next frame is intact.
        events = decoder.feed(FrameCodec.encode([0x02, 0x03]))
        XCTAssertEqual(events, [.frame([0x02, 0x03])])
        XCTAssertEqual(decoder.finish(), [])
    }

    func testAFrameExactlyAtTheLimitStillDecodes() {
        let limit = FrameCodec.maximumPayloadBytes
        let atLimit = Array(repeating: UInt8(0x01), count: limit)

        var decoder = FrameDecoder()
        XCTAssertEqual(decoder.feed(FrameCodec.encode(atLimit)), [.frame(atLimit)])
    }

    func testAnOversizedFrameWithEscapedBytesResynchronisesToTheNextFrame() {
        let limit = FrameCodec.maximumPayloadBytes
        // Escaped delimiters inside the frame being dropped must not be read as
        // its terminator.
        var oversized = Array(repeating: UInt8(0x01), count: limit)
        oversized += [0xAD, 0xAB, 0xAC]

        var decoder = FrameDecoder()
        var events = decoder.feed(FrameCodec.encode(oversized))
        XCTAssertEqual(events, [.malformed(.frameTooLarge(limit: limit))])

        events = decoder.feed(FrameCodec.encode([0x07]))
        XCTAssertEqual(events, [.frame([0x07])])
    }

    func testResetDiscardsAnOpenFrameWithoutReportingIt() {
        var decoder = FrameDecoder()
        XCTAssertEqual(decoder.feed([0xAB, 0x01, 0x02]), [])
        decoder.reset()

        XCTAssertEqual(decoder.feed(FrameCodec.encode([0x03])), [.frame([0x03])])
        XCTAssertEqual(decoder.finish(), [])
    }

    func testWholeBufferDecodeSurfacesTruncationAsATypedError() {
        XCTAssertThrowsError(try FrameCodec.decode([0xAB, 0x01])) { error in
            XCTAssertEqual(error as? FrameDecoder.MalformedError, .unterminatedFrame(byteCount: 1))
        }
        XCTAssertThrowsError(try FrameCodec.decode([0xAD])) { error in
            XCTAssertEqual(error as? FrameDecoder.MalformedError, .strayEndOfFrame)
        }
    }

    // MARK: - The codec's boundary

    /// Frame codec seam (spec seam 1): bytes in, bytes out.
    ///
    /// What is asserted here is the seam's *behaviour*: encoding is a pure
    /// function of the bytes and decoding is driven by nothing but the bytes, so
    /// no transport state can be influencing either. The companion guard that
    /// the codec's source imports no framework at all is textual, and it lives
    /// in `scripts/lint.sh` rather than here: an XCTest in this bundle runs
    /// inside Tempered.app, and reading the checkout from a test made the app
    /// ask for ~/Documents access on every run. The gate is not weaker — the
    /// lint stage fails the build before this test is even reached.
    func testTheCodecIsAPureBytesInBytesOutFunction() throws {
        let payload: [UInt8] = [0x01, 0xAB, 0xAC, 0xAD, 0x02]

        // Same bytes in, same bytes out, every time: no clock, no connection,
        // no ambient state can reach the encoded form.
        let encoded = FrameCodec.encode(payload)
        XCTAssertEqual(encoded, FrameCodec.encode(payload))
        XCTAssertEqual(encoded, FrameCodec.encode(payload[...]))

        // And the bytes alone determine the decoded payload.
        XCTAssertEqual(try FrameCodec.decode(encoded), [payload])
        XCTAssertEqual(try FrameCodec.decode(FrameCodec.encode([])), [[]])
    }
}
