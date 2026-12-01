/// The ZMK Studio **Frame** envelope: SOF/EOF delimited, ESC byte-stuffed,
/// carrying one serialized protobuf message. No length field, no checksum.
///
/// The wire grammar is recovered from firmware source (`app/src/studio/
/// msg_framing.*` in the fork), not inferred:
///
///     frame := SOF byte* EOF
///     byte  := ESC any | any-but-(SOF|ESC|EOF)
///     SOF = 0xAB   ESC = 0xAC   EOF = 0xAD
///
/// Bytes in, bytes out. This type knows nothing about CoreBluetooth, IOKit,
/// sockets, MTU chunking, GATT indication confirmation, or request correlation:
/// transport policy belongs to the `Transport` and RPC layers, and this file
/// imports nothing beyond the standard library so it cannot grow those
/// concerns by accident. Payload contents are opaque here — whether the bytes
/// parse as protobuf is the RPC layer's question.
enum FrameCodec {
    /// Frame delimiter that starts an envelope.
    static let startOfFrame: UInt8 = 0xAB

    /// Byte-stuffing escape. The byte after it is literal payload.
    static let escape: UInt8 = 0xAC

    /// Frame delimiter that ends an envelope.
    static let endOfFrame: UInt8 = 0xAD

    /// Largest payload `FrameDecoder` will assemble before it abandons a frame.
    ///
    /// A sanity bound, not a transport policy: it keeps the decoder's buffer
    /// finite when a peer desynchronises or a hostile stream never terminates a
    /// frame. Real payloads are single protobuf messages of a few bytes; the
    /// limit is generous enough that tripping it means the stream is broken.
    static let maximumPayloadBytes = 8 * 1024

    /// Bytes on the wire for one payload: SOF, the escaped payload, EOF.
    ///
    /// Every SOF, ESC and EOF byte in the payload is preceded by ESC
    /// (`ESC any` in the grammar), which is what keeps a payload byte from being
    /// read as a delimiter.
    static func encode(_ payload: some Sequence<UInt8>) -> [UInt8] {
        var frame: [UInt8] = [startOfFrame]
        for byte in payload {
            if byte == startOfFrame || byte == escape || byte == endOfFrame {
                frame.append(escape)
            }
            frame.append(byte)
        }
        frame.append(endOfFrame)
        return frame
    }

    /// Whole-buffer convenience for callers holding a complete frame, such as
    /// golden-vector checks and tests.
    ///
    /// Returns every payload the bytes contain and throws the first
    /// malformation encountered. A caller reading a live stream needs per-frame
    /// recovery instead, so it should drive `FrameDecoder` directly.
    static func decode(_ bytes: some Sequence<UInt8>) throws -> [[UInt8]] {
        var decoder = FrameDecoder()
        var payloads: [[UInt8]] = []
        for event in decoder.feed(bytes) {
            switch event {
            case .frame(let payload): payloads.append(payload)
            case .malformed(let error): throw error
            }
        }
        for event in decoder.finish() {
            switch event {
            case .frame(let payload): payloads.append(payload)
            case .malformed(let error): throw error
            }
        }
        return payloads
    }
}

/// Incremental Frame decoder: feed it bytes as they arrive, get frames out.
///
/// Chunk boundaries are irrelevant to the result — a frame split anywhere,
/// including between an ESC and the byte it escapes, reassembles exactly as it
/// was encoded. The decoder holds only the payload bytes of the frame currently
/// in flight (bounded by `FrameCodec.maximumPayloadBytes`) and its place in a
/// five-state machine (idle, in frame, escaping, and the two drop states that
/// discard the tail of an oversized frame).
///
/// ## Recovery policy
///
/// The firmware does not promise a clean stream, so every malformation is a
/// *report and continue*: the decoder emits a `MalformedError` event and
/// resynchronises on the next SOF rather than wedging. Bytes outside a frame
/// carry no meaning, so they are discarded rather than guessed at:
///
/// - **Garbage before SOF** (any byte while idle, including a stray ESC) is
///   discarded silently. A peer that resets mid-frame leaves noise, not
///   errors; reporting it would flood the log for a stream that is already
///   recovering.
/// - **A stray EOF while idle** reports `.strayEndOfFrame`. It cannot start
///   anything and the decoder is already resynchronised, so this is
///   informational: the tail of a truncated stream or line noise.
/// - **An unescaped SOF while a frame is in flight** means the frame lost its
///   EOF (the sender truncated, or a delimiter was dropped). The partial
///   payload is dropped and reported as `.unterminatedFrame(byteCount:)`; that
///   same SOF opens the next frame, so nothing after it is lost.
/// - **An ESC followed by EOF is not an error**: `ESC any` makes the EOF a
///   literal payload byte, which is exactly how a payload containing 0xAD
///   travels. Only an ESC with *no* following byte at end of stream is
///   truncation, reported by `finish()`.
/// - **An unterminated frame at end of stream** is reported by `finish()` as
///   `.unterminatedFrame(byteCount:)`, then the decoder resets to idle.
/// - **Exceeding `maximumPayloadBytes`** reports `.frameTooLarge(limit:)` once
///   and drops bytes up to the next unescaped EOF, then resynchronises; the
///   buffer is released before that, so it never grows without bound.
struct FrameDecoder {
    /// One thing the decoder learned from the bytes it was given, in stream
    /// order. A single chunk can yield several frames, or a frame then an error.
    enum Event: Equatable {
        /// A complete frame's payload, delimiters and stuffing removed.
        case frame([UInt8])

        /// The stream was malformed; the decoder has already resynchronised.
        case malformed(MalformedError)
    }

    /// Everything that can go wrong on the wire. Typed, so no caller has to
    /// match on strings, and non-fatal, so one bad frame cannot stop a session.
    enum MalformedError: Error, Equatable {
        /// An EOF arrived while no frame was open — a truncated stream's tail
        /// or noise. The decoder stays idle.
        case strayEndOfFrame

        /// A frame was abandoned before its EOF, either because a new SOF
        /// arrived or because the stream ended while it was open.
        /// `byteCount` is how many payload bytes were discarded with it.
        case unterminatedFrame(byteCount: Int)

        /// A payload grew past `limit` bytes; the frame was dropped and the
        /// decoder skipped ahead to its EOF.
        case frameTooLarge(limit: Int)
    }

    private enum State {
        case idle
        case inFrame
        case escapingInFrame
        case droppingOversizedFrame
        case escapingInOversizedFrame
    }

    private var payload: [UInt8] = []
    private var state: State = .idle

    /// Decodes whatever the bytes complete, in order.
    mutating func feed(_ bytes: some Sequence<UInt8>) -> [Event] {
        var events: [Event] = []
        for byte in bytes {
            step(byte, into: &events)
        }
        return events
    }

    /// Signals that no more bytes are coming, so an open frame is truncated
    /// rather than merely incomplete. Discards any partial frame and resets the
    /// decoder, so it is ready for a new stream.
    mutating func finish() -> [Event] {
        var events: [Event] = []
        switch state {
        case .inFrame, .escapingInFrame:
            events.append(.malformed(.unterminatedFrame(byteCount: payload.count)))
        case .idle, .droppingOversizedFrame, .escapingInOversizedFrame:
            // Nothing to report: the oversized frame was already reported, and
            // an idle decoder has nothing open.
            break
        }
        reset()
        return events
    }

    /// Drops any frame in flight without reading further. For a caller that has
    /// deliberately given up on the stream — not a decode failure — such as a
    /// reconnect that must not splice a new stream onto a stale partial frame.
    mutating func reset() {
        payload = []
        state = .idle
    }

    private mutating func step(_ byte: UInt8, into events: inout [Event]) {
        switch state {
        case .idle:
            switch byte {
            case FrameCodec.startOfFrame:
                payload = []
                state = .inFrame
            case FrameCodec.escape:
                break  // An escape means nothing outside a frame.
            case FrameCodec.endOfFrame:
                events.append(.malformed(.strayEndOfFrame))
            default:
                break  // Garbage before SOF: the price of resynchronising.
            }

        case .inFrame:
            switch byte {
            case FrameCodec.escape:
                state = .escapingInFrame
            case FrameCodec.endOfFrame:
                events.append(.frame(payload))
                payload = []
                state = .idle
            case FrameCodec.startOfFrame:
                // A conforming encoder escapes payload SOF bytes, so this one
                // is a delimiter: the open frame lost its EOF.
                events.append(.malformed(.unterminatedFrame(byteCount: payload.count)))
                payload = []
                state = .inFrame
            default:
                append(byte, into: &events)
            }

        case .escapingInFrame:
            // `ESC any`: the next byte is literal, delimiters included.
            state = .inFrame
            append(byte, into: &events)

        case .droppingOversizedFrame:
            switch byte {
            case FrameCodec.escape:
                state = .escapingInOversizedFrame
            case FrameCodec.endOfFrame:
                state = .idle
            default:
                break
            }

        case .escapingInOversizedFrame:
            // Skip the escaped byte with its escape, so an escaped EOF cannot
            // end the frame we are discarding.
            state = .droppingOversizedFrame
        }
    }

    private mutating func append(_ byte: UInt8, into events: inout [Event]) {
        guard payload.count < FrameCodec.maximumPayloadBytes else {
            // Release the buffer, report once, and skip to the frame's EOF so
            // the next real frame is decoded cleanly.
            payload = []
            state = .droppingOversizedFrame
            events.append(.malformed(.frameTooLarge(limit: FrameCodec.maximumPayloadBytes)))
            return
        }
        payload.append(byte)
    }
}
