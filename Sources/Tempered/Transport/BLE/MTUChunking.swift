/// The ATT layer's numbers, as the BLE transport must respect them.
///
/// A GATT write carries an opcode and an attribute handle ahead of the value, so
/// the largest value one write can carry is **`ATT_MTU − 3`**. The BLE spec's
/// floor for `ATT_MTU` is 23 bytes, so 20 bytes is the smallest write payload any
/// keyboard may be assumed to accept — and the number to fall back on when the OS
/// cannot say what was negotiated.
///
/// Nothing here is read off the firmware. The firmware says nothing about MTU;
/// the number is the link's, negotiated by the two radios, and the transport's
/// only job is never to exceed it.
enum ATTMaximumTransmissionUnit {
    /// Opcode (1 byte) + attribute handle (2 bytes).
    static let writeOverhead = 3

    /// The BLE spec's minimum `ATT_MTU`.
    static let minimum = 23

    /// What one write can carry at the spec's minimum MTU: 20 bytes.
    static let defaultWritePayloadSize = minimum - writeOverhead

    /// The write payload for a negotiated `ATT_MTU`.
    ///
    /// Clamped at 1 rather than allowed to reach 0: an MTU below 4 cannot carry a
    /// write at all, and a zero-length limit inside the chunker would be an
    /// infinite loop instead of a failure. `BLEChunking` refuses a non-positive
    /// limit outright, so this only ever produces a number that makes progress.
    static func writePayloadSize(mtu: Int) -> Int {
        max(1, mtu - writeOverhead)
    }
}

/// Splits one Frame into the writes a GATT link can carry.
///
/// The `Transport` contract says a transport may split a Frame into whatever
/// chunks its link requires but must never re-frame, reorder or merge Frames —
/// this is that split, and it is the only thing that knows about MTU. Bytes are
/// copied in order, so `chunks.of(frame, limit).flatMap { $0 } == frame` always;
/// a Frame that fits is one write, a Frame that is an exact multiple of the limit
/// produces no short trailing write, and a Frame larger than the limit is spread
/// over as many writes as it takes.
enum BLEChunking {
    /// Why a Frame cannot be split.
    enum Failure: Error, Equatable {
        /// A write limit of zero or less: there is no length of bytes that could
        /// travel, so refusing is the only honest answer.
        case unusableWritePayloadSize(Int)
    }

    /// `frame` split into pieces of at most `writePayloadSize` bytes, in order.
    ///
    /// An empty Frame yields no writes rather than one empty write: there is
    /// nothing to put on the wire, and a zero-length ATT write is not something
    /// the firmware would treat as a Frame.
    static func chunks(of frame: [UInt8], writePayloadSize: Int) throws -> [[UInt8]] {
        guard writePayloadSize > 0 else {
            throw Failure.unusableWritePayloadSize(writePayloadSize)
        }
        guard !frame.isEmpty else { return [] }

        var chunks: [[UInt8]] = []
        chunks.reserveCapacity(chunkCount(forFrameBytes: frame.count, writePayloadSize: writePayloadSize) ?? 0)
        var start = frame.startIndex
        while start < frame.endIndex {
            let end = frame.index(start, offsetBy: writePayloadSize, limitedBy: frame.endIndex)
                ?? frame.endIndex
            chunks.append(Array(frame[start..<end]))
            start = end
        }
        return chunks
    }

    /// How many writes `chunks(of:writePayloadSize:)` will produce, without
    /// splitting — cheap enough to answer before allocating.
    ///
    /// `nil` for a limit that cannot carry anything, so the caller cannot get a
    /// count that disagrees with the split.
    static func chunkCount(forFrameBytes bytes: Int, writePayloadSize: Int) -> Int? {
        guard writePayloadSize > 0, bytes >= 0 else { return nil }
        return (bytes + writePayloadSize - 1) / writePayloadSize
    }
}
