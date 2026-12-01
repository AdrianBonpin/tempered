import Darwin
import Foundation

/// One live USB serial link: the `Transport` an open CDC-ACM port exposes.
///
/// This is a thin adapter and deliberately nothing more. What it does is what the
/// kernel requires and no more:
///
/// - **Reads are a `DispatchSourceRead` on the tty's file descriptor.** Bytes are
///   read as they arrive and handed on in the order the kernel returned them,
///   with no re-framing: a chunk boundary may fall anywhere, including between an
///   ESC and the byte it escapes, which is exactly what `FrameDecoder` expects.
///   There is no MTU to respect on a CDC-ACM link — a Frame goes out as one
///   `write(2)` — so unlike `BLETransport` there is nothing to chunk.
/// - **Writes are whole Frames, one at a time.** The RPC client has a single
///   writer, and each Frame is written to completion before the next is accepted;
///   a short write is continued, `EINTR` retried, and a port that stops accepting
///   bytes times out rather than wedging the session's writer forever.
/// - **The read side ending is the link ending.** A tty returns 0 only when the
///   device behind it is gone, and a yanked USB cable returns `EIO`; both are
///   reported as a disconnected link with a typed reason
///   (`SerialFailureMapping.lossError`), which is what the session turns into the
///   visible drop and the Reconnect offer.
///
/// Everything above this file — the RPC client — sees only `Transport`.
final class SerialTransport: Transport, @unchecked Sendable {
    /// Bytes and connection-state events from the keyboard.
    nonisolated let events: AsyncStream<TransportEvent>

    private let inbox: AsyncStream<TransportEvent>.Continuation

    /// The tty's file descriptor, owned here: it is closed exactly once, when the
    /// dispatch source is cancelled or when a link ends before it started.
    private let descriptor: Descriptor

    /// The port's name, for the failure copy.
    let portName: String

    /// Reports the link's terminal failure to the driver, so the connect screen
    /// can explain a drop in the right words. Called once.
    private let onFailure: @Sendable (SerialLinkError) -> Void

    /// Where reads are serviced. A `DispatchQueue` rather than a task because
    /// `read(2)` blocks: blocking a cooperative-pool thread is how a Swift
    /// concurrency app deadlocks itself.
    private let readQueue: DispatchQueue

    /// Where writes are performed, for the same reason: the caller is an actor
    /// whose job is not to sit in a system call.
    private let writeQueue: DispatchQueue

    /// How long one Frame may take to be accepted by the port before the link is
    /// declared failed. Generous — a Frame is tens of bytes on a USB link — but
    /// finite, because "the app never hangs" includes the writer.
    private let writeTimeout: Duration

    private let lock = NSLock()
    private var isClosed = false
    private var readSource: DispatchSourceRead?

    /// The largest read a single turn will take off the port. A Frame's payload is
    /// bounded by `FrameCodec.maximumPayloadBytes`, and this is the size a serial
    /// buffer typically hands over in one go.
    private static let readBufferBytes = 4096

    init(
        fileDescriptor: Int32,
        portName: String,
        writeTimeout: Duration = .seconds(5),
        onFailure: @escaping @Sendable (SerialLinkError) -> Void
    ) {
        self.descriptor = Descriptor(fileDescriptor)
        self.portName = portName
        self.writeTimeout = writeTimeout
        self.onFailure = onFailure
        self.readQueue = DispatchQueue(label: "com.adrianbonpin.tempered.serial.read")
        self.writeQueue = DispatchQueue(label: "com.adrianbonpin.tempered.serial.write")
        (events, inbox) = AsyncStream.makeStream(of: TransportEvent.self)
    }

    /// Announces the link and starts reading. Called by the driver once the tty is
    /// open and in raw mode.
    func begin() {
        let source = DispatchSource.makeReadSource(
            fileDescriptor: descriptor.value,
            queue: readQueue
        )
        source.setEventHandler { [weak self] in self?.drain() }
        // The descriptor outlives the transport object in every path that
        // matters, so the cancel handler holds it rather than the transport: a
        // released transport whose source was cancelled still closes the fd.
        source.setCancelHandler { [descriptor] in descriptor.close() }

        lock.lock()
        let alreadyClosed = isClosed
        if !alreadyClosed { readSource = source }
        lock.unlock()

        guard !alreadyClosed else {
            source.cancel()
            return
        }
        inbox.yield(.connected)
        source.resume()
    }

    // MARK: - Transport

    func write(_ frame: [UInt8]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            writeQueue.async { [self] in
                do {
                    try writeAll(frame)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Ends the link locally — a deliberate teardown, as leaving a session is.
    func close() {
        finish(reason: .closed, failure: nil)
    }

    // MARK: - Reads

    /// Takes everything the port has, and reports the end if there is one.
    private func drain() {
        var buffer = [UInt8](repeating: 0, count: Self.readBufferBytes)
        while true {
            let count = buffer.withUnsafeMutableBytes { raw in
                Darwin.read(descriptor.value, raw.baseAddress, raw.count)
            }

            if count > 0 {
                inbox.yield(.bytes(Array(buffer[0..<count])))
                continue
            }
            if count == 0 {
                // End of stream on a tty: the device behind it is gone.
                finish(
                    reason: .linkLost,
                    failure: SerialFailureMapping.lossError(name: portName, end: .endOfStream)
                )
                return
            }

            let failure = errno
            if failure == EINTR { continue }
            if failure == EAGAIN || failure == EWOULDBLOCK { return }
            finish(
                reason: .transportFailure,
                failure: SerialFailureMapping.lossError(
                    name: portName,
                    end: .failed(SerialFailureMapping.code(forErrno: failure))
                )
            )
            return
        }
    }

    // MARK: - Writes

    /// Writes one whole Frame, continuing short writes and waiting for the port
    /// to become writable rather than dropping bytes.
    private func writeAll(_ frame: [UInt8]) throws {
        guard !frame.isEmpty else { return }
        var offset = 0
        let deadline = ContinuousClock.now + writeTimeout

        while offset < frame.count {
            try checkOpen()

            let written = frame.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return Darwin.write(descriptor.value, base.advanced(by: offset), frame.count - offset)
            }

            if written > 0 {
                offset += written
                continue
            }
            if written < 0 {
                let failure = errno
                if failure == EINTR { continue }
                if failure != EAGAIN && failure != EWOULDBLOCK {
                    let code = SerialFailureMapping.code(forErrno: failure)
                    let error = SerialFailureMapping.writeError(name: portName, code: code)
                    finish(reason: .transportFailure, failure: error)
                    throw error
                }
            }

            // Not writable yet: wait for the port, but never forever.
            let remaining = ContinuousClock.now.duration(to: deadline)
            guard remaining > .zero else {
                let error = SerialLinkError.writeFailed(name: portName, code: .ioError)
                finish(reason: .transportFailure, failure: error)
                throw error
            }
            var descriptorSet = pollfd(
                fd: descriptor.value,
                events: Int16(POLLOUT),
                revents: 0
            )
            _ = Darwin.poll(&descriptorSet, 1, Self.pollSliceMilliseconds)
        }
    }

    /// How long one wait for writability blocks before the deadline is re-checked —
    /// short, so `finish` from a read failure is noticed promptly by a waiting
    /// writer too.
    private static let pollSliceMilliseconds: Int32 = 100

    private func checkOpen() throws {
        lock.lock()
        let closed = isClosed
        lock.unlock()
        if closed { throw SerialLinkError.linkLost(name: portName) }
    }

    // MARK: - Failure

    private func finish(reason: TransportDisconnectReason, failure: SerialLinkError?) {
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        isClosed = true
        let source = readSource
        readSource = nil
        lock.unlock()

        if let source {
            source.cancel()
        } else {
            // A link that ended before it began still owns its descriptor.
            descriptor.close()
        }

        if reason != .closed {
            onFailure(failure ?? .linkLost(name: portName))
        }
        inbox.yield(.disconnected(reason))
        inbox.finish()
    }
}

/// One tty's file descriptor, closed at most once.
///
/// The descriptor is referenced by the transport, by the source's cancel handler
/// and by a write in flight, in any order, from two queues — so closing it is its
/// own small object with its own lock rather than a flag spread across all three.
private final class Descriptor: @unchecked Sendable {
    let value: Int32
    private let lock = NSLock()
    private var isClosed = false

    init(_ value: Int32) {
        self.value = value
    }

    func close() {
        lock.lock()
        let alreadyClosed = isClosed
        isClosed = true
        lock.unlock()
        guard !alreadyClosed else { return }
        _ = Darwin.close(value)
    }
}
