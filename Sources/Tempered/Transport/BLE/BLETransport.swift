import CoreBluetooth
import Foundation

/// One live BLE link: the `Transport` a connected keyboard exposes.
///
/// This is a thin adapter and deliberately nothing more. What it does is what the
/// hardware requires and no more:
///
/// - **Writes are chunked to the negotiated MTU.** `BLETransport` asks the
///   peripheral for its write length (which CoreBluetooth already reports as
///   `ATT_MTU − 3`) and splits the Frame with `BLEChunking`. Each chunk is written
///   `.withResponse` and awaited before the next is queued, so two chunks can
///   never be outstanding at once and the keyboard's ATT buffer never sees more
///   than one write it has not acknowledged.
/// - **Inbound values are indications, and they are confirmed in order.**
///   CoreBluetooth sends the ATT confirmation when the delegate callback returns,
///   so the bytes are applied *synchronously* inside that callback and confirmed
///   before it returns. Handing the value to a task and returning would let the OS
///   confirm and deliver the next indication while the first was still unhandled —
///   which is exactly the "fire-and-forget indications" the wire discipline
///   forbids. `IndicationSequencer` keeps the accounting, and an arrival while one
///   is still unconfirmed is reported as a failed link rather than a reply that
///   may be out of order.
/// - **A refused write is typed, not swallowed.** The Studio characteristic
///   requires an encrypted link (standard ZMK pairing), so a plain link is refused
///   by the keyboard's ATT layer; `BLEFailureMapping` turns that refusal into
///   `.encryptionRequired`, which is a pairing problem and not a retry.
///
/// Everything above this file — the RPC client — sees only `Transport`.
final class BLETransport: NSObject, Transport, @unchecked Sendable {
    /// Bytes and connection-state events from the keyboard.
    nonisolated let events: AsyncStream<TransportEvent>

    private let inbox: AsyncStream<TransportEvent>.Continuation

    /// The connected peripheral. CoreBluetooth calls its delegate on the queue the
    /// central manager was created with (the main queue, in `CoreBluetoothDriver`).
    private let peripheral: CBPeripheral

    /// The Studio characteristic: writes out, indications in.
    let characteristic: CBCharacteristic

    /// The keyboard's advertised name, for typed errors and their copy.
    let keyboardName: String

    /// Reports the link's terminal failure to the driver, so the connect screen can
    /// explain a drop in the right words. Called once.
    private let onFailure: @Sendable (BLELinkError) -> Void

    private let lock = NSLock()
    private var sequencer = IndicationSequencer()
    private var pendingWrite: CheckedContinuation<Void, any Error>?
    private var isClosed = false

    /// The link's one ATT transaction slot: every chunk write takes it, and a battery
    /// read holds it for its whole sequence, so the two can never interleave
    /// (`ATTTransactionGate`).
    private let attGate: ATTTransactionGate

    /// The link's Battery Service channel — enumeration, descriptor and level reads.
    /// It performs no decision of its own: what a level or a presentation format means
    /// is `BatteryService`/`BatteryEnumeration`/`BatteryReport`
    /// (`BLETransport+Battery.swift`).
    let batteryChannel: BatteryChannelReader

    init(
        peripheral: CBPeripheral,
        characteristic: CBCharacteristic,
        keyboardName: String,
        onFailure: @escaping @Sendable (BLELinkError) -> Void
    ) {
        self.peripheral = peripheral
        self.characteristic = characteristic
        self.keyboardName = keyboardName
        self.onFailure = onFailure
        let gate = ATTTransactionGate()
        attGate = gate
        batteryChannel = BatteryChannelReader(peripheral: peripheral, gate: gate)
        (events, inbox) = AsyncStream.makeStream(of: TransportEvent.self)
        super.init()
    }

    /// The largest value one write may carry, in bytes: `ATT_MTU − 3` as
    /// CoreBluetooth reports it, or the spec's floor of 20 when the OS declines to
    /// say (which it does before the link's first write on some Macs).
    var maximumWriteBytes: Int {
        let negotiated = peripheral.maximumWriteValueLength(for: .withResponse)
        return negotiated > 0 ? negotiated : ATTMaximumTransmissionUnit.defaultWritePayloadSize
    }

    /// Takes over the peripheral's delegate, subscribes to indications and
    /// announces the link. Called by the driver once the characteristic and its
    /// indication property have been confirmed.
    func begin() {
        peripheral.delegate = self
        inbox.yield(.connected)
        peripheral.setNotifyValue(true, for: characteristic)
    }

    // MARK: - Transport

    func write(_ frame: [UInt8]) async throws {
        let chunks: [[UInt8]]
        do {
            chunks = try BLEChunking.chunks(of: frame, writePayloadSize: maximumWriteBytes)
        } catch {
            // A limit of zero means CoreBluetooth reported no usable write length
            // *and* the fallback was rejected, which cannot happen with a real
            // peripheral. Refuse rather than truncate: a partial frame is worse
            // than a failed write.
            throw BLELinkError.writeRefused(name: keyboardName, code: .other)
        }
        for chunk in chunks {
            try await attGate.withExclusive { try await writeChunk(chunk) }
        }
    }

    /// Ends the link locally — a deliberate teardown, as leaving a session is.
    func close() {
        finish(reason: .closed, failure: nil)
    }

    /// The OS or the keyboard ended the link. Called by the central's delegate.
    func linkLost(failure: BLELinkError? = nil) {
        finish(reason: .linkLost, failure: failure)
    }

    // MARK: - Writes

    private func writeChunk(_ chunk: [UInt8]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            lock.lock()
            if isClosed {
                lock.unlock()
                continuation.resume(throwing: BLELinkError.linkLost(name: keyboardName))
                return
            }
            pendingWrite = continuation
            lock.unlock()
            // `.withResponse` is what gives this call an acknowledgement to wait
            // for. A `.withoutResponse` write would have nothing to sequence a
            // chunk boundary against, and the next chunk could land before this
            // one had.
            peripheral.writeValue(Data(chunk), for: characteristic, type: .withResponse)
        }
    }

    private func takePendingWrite() -> CheckedContinuation<Void, any Error>? {
        lock.lock()
        defer { lock.unlock() }
        let pending = pendingWrite
        pendingWrite = nil
        return pending
    }

    // MARK: - Failure

    private func finish(reason: TransportDisconnectReason, failure: BLELinkError?) {
        lock.lock()
        if isClosed {
            lock.unlock()
            return
        }
        isClosed = true
        let pending = pendingWrite
        pendingWrite = nil
        sequencer.reset()
        lock.unlock()

        // A battery read parked on a callback gets no answer from a link that is gone;
        // releasing it here is what keeps the read-out from waiting forever.
        batteryChannel.close()

        if reason != .closed {
            onFailure(failure ?? .linkLost(name: keyboardName))
        }
        pending?.resume(throwing: failure ?? BLELinkError.linkLost(name: keyboardName))
        inbox.yield(.disconnected(reason))
        inbox.finish()
    }
}

// MARK: - CoreBluetooth delegate

extension BLETransport: CBPeripheralDelegate {
    /// The keyboard answered a write: the chunk is on the wire.
    func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        let pending = takePendingWrite()
        guard let error else {
            pending?.resume()
            return
        }
        pending?.resume(
            throwing: BLEFailureMapping.writeError(
                name: keyboardName,
                code: CoreBluetoothFailure.code(of: error)
            )
        )
    }

    /// One indication. Applied here, synchronously, so the ATT confirmation
    /// CoreBluetooth sends when this returns is exactly what releases the next one.
    ///
    /// A value for any **other** characteristic is not a Studio indication and never
    /// reaches the sequencer: a Battery Level read (or the proxy's per-half
    /// notification) goes to the battery channel instead, matched by identity. That
    /// single branch is what makes it safe for one delegate to serve both channels —
    /// and the invariant it rests on (a Battery Level is not the Studio
    /// characteristic) is pinned in `BatteryServiceTests`.
    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard characteristic === self.characteristic else {
            batteryChannel.didUpdateValue(of: characteristic, error: error)
            return
        }

        if let error {
            finish(
                reason: .transportFailure,
                failure: BLEFailureMapping.lossError(
                    name: keyboardName,
                    code: CoreBluetoothFailure.code(of: error)
                )
            )
            return
        }
        guard let value = characteristic.value, !value.isEmpty else {
            // An empty indication carries no bytes; there is nothing to confirm
            // beyond the confirmation the OS already sent.
            return
        }

        lock.lock()
        let outcome = sequencer.receive([UInt8](value))
        lock.unlock()

        switch outcome {
        case .deliver(let bytes):
            inbox.yield(.bytes(bytes))
            lock.lock()
            sequencer.confirm()
            lock.unlock()

        case .unconfirmedArrival:
            // Two indications in flight at once is not a GATT indication channel
            // any more, and the reply order the RPC client correlates against is
            // already untrustworthy. Fail the link visibly instead of delivering a
            // reply that may belong before the one still being handled.
            finish(reason: .transportFailure, failure: BLELinkError.linkLost(name: keyboardName))
        }
    }

    /// The subscription to indications, or a failure to make one.
    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        guard let error else { return }
        finish(
            reason: .transportFailure,
            failure: BLEFailureMapping.lossError(
                name: keyboardName,
                code: CoreBluetoothFailure.code(of: error)
            )
        )
    }

    /// Characteristic discovery on a Battery Service: the battery channel's answer, not
    /// the connect's. The Studio characteristic was discovered by the driver before
    /// this transport took the delegate, so nothing about the session depends on this
    /// callback — and the reader ignores any service it did not park on.
    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: (any Error)?
    ) {
        batteryChannel.didDiscoverCharacteristics(of: service, error: error)
    }

    /// Descriptor discovery and descriptor values are the battery channel's alone: the
    /// Studio characteristic carries no descriptor this app reads.
    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverDescriptorsFor characteristic: CBCharacteristic,
        error: (any Error)?
    ) {
        batteryChannel.didDiscoverDescriptors(of: characteristic, error: error)
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor descriptor: CBDescriptor,
        error: (any Error)?
    ) {
        batteryChannel.didUpdateValue(of: descriptor, error: error)
    }
}

/// Classifies a CoreBluetooth error into the app's own vocabulary.
///
/// The only place a `CBError`/`CBATTError` domain is looked at. Everything above
/// reasons about `BLEFailureCode`, which the tests can construct — a unit test
/// cannot fabricate a `CBError`.
enum CoreBluetoothFailure {
    static func code(of error: any Error) -> BLEFailureCode {
        let error = error as NSError
        switch error.domain {
        case CBATTErrorDomain:
            guard let code = CBATTError.Code(rawValue: error.code) else { return .other }
            switch code {
            case .insufficientAuthentication: return .insufficientAuthentication
            case .insufficientEncryption: return .insufficientEncryption
            case .insufficientEncryptionKeySize: return .insufficientKeySize
            default: return .other
            }

        case CBErrorDomain:
            guard let code = CBError.Code(rawValue: error.code) else { return .other }
            switch code {
            case .notConnected: return .notConnected
            case .connectionTimeout: return .connectionTimeout
            case .peripheralDisconnected: return .peerDisconnected
            case .connectionFailed: return .connectionFailed
            case .operationCancelled: return .cancelled
            default: return .other
            }

        default:
            return .other
        }
    }
}
