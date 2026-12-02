import CoreBluetooth
import Foundation

/// The link's **Battery Service** channel: one read of every Battery Service instance,
/// multiplexed onto the peripheral delegate the Studio transport already owns.
///
/// This is the only file in the app that touches a `CBPeripheral` for battery, and it
/// deliberately decides nothing: what a descriptor or a level byte means, which
/// instance is a proxied half, what the Session section says — all of that is
/// `BatteryService`/`BatteryEnumeration`/`BatteryReport`, which are plain Swift and
/// tested without a radio. What is left here is the ATT round trips, and three rules
/// that keep them out of the Studio conversation:
///
/// 1. **Routed by identity, not by shape.** A value that arrives belongs to the
///    characteristic CoreBluetooth says it does; a Battery Level is never fed to the
///    indication sequencer, and a Studio indication is never treated as a level. This
///    is what makes it safe for one delegate to serve both (`BLETransport`'s
///    `didUpdateValueFor`).
/// 2. **One transaction at a time.** The whole read holds the link's `ATTTransactionGate`,
///    and each Frame write takes the same gate, so no Frame is written between two
///    reads and no read is issued mid-Frame (`ATTTransactionGate`).
/// 3. **Only inside a live session.** Reads are asked for by `BatteryReadout`, which
///    only exists for a live Bluetooth session and only reads through the transport
///    that session already owns — nothing here can open, wake or scan for a link
///    ([ADR 0004](../../../../docs/adr/0004-non-rpc-device-surfaces.md)).
///
/// ## Why it waits on callbacks rather than polling
///
/// CoreBluetooth answers GATT work asynchronously through the delegate, and the
/// transport *is* that delegate, so each step parks on one `CheckedContinuation`
/// resolved by the matching callback. Exactly one step is outstanding at a time — one
/// characteristic-discovery, one descriptor-discovery, one value read — so the
/// bookkeeping is a single `pending` slot rather than a table keyed by object. A link
/// that dies resolves the parked step with "nothing", which is why a read never hangs
/// on a peripheral that went away; `close()` is called from the transport's teardown.
///
/// A connected peripheral that simply never answers a GATT read has no deadline here:
/// the read-out then stays in its in-flight state ("Reading…") rather than printing a
/// number, which is the honest failure. There is no timer in this file, and adding one
/// would not make a silent firmware communicate.
final class BatteryChannelReader: @unchecked Sendable {
    /// The connected peripheral. Delegate callbacks arrive on the main queue
    /// (`CoreBluetoothDriver` creates the central manager with `queue: .main`).
    private let peripheral: CBPeripheral

    /// The link's one ATT transaction slot, shared with the Frame writes.
    private let gate: ATTTransactionGate

    private let lock = NSLock()

    /// The one callback the read is waiting on.
    private var parked: Parked?

    /// Whether the link is gone. Every step then answers "nothing" instead of waiting
    /// for a callback that will never come.
    private var isClosed = false

    init(peripheral: CBPeripheral, gate: ATTTransactionGate) {
        self.peripheral = peripheral
        self.gate = gate
    }

    /// One parked step: the GATT work asked for, the object whose callback answers it
    /// (matched by identity), and the continuation to resolve.
    private enum Parked {
        // Boolean answers for the two discovery steps: CoreBluetooth hands the
        // discovered objects over on `service`/`characteristic` itself, and a Bool is
        // what can cross the continuation without sending a non-Sendable array.
        case characteristics(ObjectIdentifier, CheckedContinuation<Bool, Never>)
        case descriptors(ObjectIdentifier, CheckedContinuation<Bool, Never>)
        case level(ObjectIdentifier, CheckedContinuation<Data?, Never>)
        case descriptorValue(ObjectIdentifier, CheckedContinuation<Data?, Never>)
    }

    // MARK: - The read

    /// Enumerates every Battery Service instance and reads each level, in enumeration
    /// order, with the link's ATT slot held for the whole sequence.
    ///
    /// - Returns: one reading per instance, or `[]` when the link serves no Battery
    ///   Service (or is gone). An empty answer is a fact, not an error.
    func readAll() async -> [BatteryReading] {
        await gate.withExclusive { await readAllLocked() }
    }

    private func readAllLocked() async -> [BatteryReading] {
        guard !hasClosed else { return [] }

        // The driver discovers *every* service at connect (`discoverServices(nil)`), so
        // the Battery Service instances are already here and their characteristics are
        // one discovery each. Services are ordered as the peripheral lists them; the
        // enumeration re-sorts by instance, so this order is only the input order.
        let services = (peripheral.services ?? []).filter {
            BatteryService.isBatteryService(BLEUUID($0.uuid.uuidString))
        }
        guard !services.isEmpty else { return [] }

        var found: [(attribute: BatteryLevelCharacteristic, characteristic: CBCharacteristic)] = []
        for (serviceIndex, service) in services.enumerated() {
            let characteristics = await discoverCharacteristics(of: service)
            let levels = characteristics.filter {
                BatteryService.isBatteryLevel(BLEUUID($0.uuid.uuidString))
            }
            for (index, characteristic) in levels.enumerated() {
                // The presentation format's description is the only thing that names a
                // proxied half, so it is read here and interpreted in the pure model.
                let description = await presentationDescription(of: characteristic)
                found.append(
                    (
                        BatteryLevelCharacteristic(
                            service: serviceIndex,
                            index: index,
                            presentationDescription: description
                        ),
                        characteristic
                    )
                )
            }
        }
        guard !found.isEmpty else { return [] }

        // The pure model decides which instance is which; this file only maps back to
        // the objects the reads need.
        let channels = BatteryEnumeration.channels(from: found.map(\.attribute))
        var characteristics: [BatteryLevelCharacteristic: CBCharacteristic] = [:]
        for entry in found { characteristics[entry.attribute] = entry.characteristic }

        var readings: [BatteryReading] = []
        for channel in channels {
            guard let characteristic = characteristics[channel.characteristic] else { continue }
            let value = await readLevel(of: characteristic)
            let percent = value.flatMap { BatteryService.percent(in: [UInt8]($0)) }
            readings.append(BatteryReading(channel: channel, percent: percent))
        }
        return readings
    }

    // MARK: - The steps

    private func discoverCharacteristics(of service: CBService) async -> [CBCharacteristic] {
        if let known = service.characteristics, !known.isEmpty { return known }
        let discovered = await withCheckedContinuation { continuation in
            guard park(.characteristics(ObjectIdentifier(service), continuation)) else {
                continuation.resume(returning: false)
                return
            }
            peripheral.discoverCharacteristics(nil, for: service)
        }
        return discovered ? (service.characteristics ?? []) : []
    }

    private func discoverDescriptors(of characteristic: CBCharacteristic) async -> [CBDescriptor] {
        if let known = characteristic.descriptors, !known.isEmpty { return known }
        let discovered = await withCheckedContinuation { continuation in
            guard park(.descriptors(ObjectIdentifier(characteristic), continuation)) else {
                continuation.resume(returning: false)
                return
            }
            peripheral.discoverDescriptors(for: characteristic)
        }
        return discovered ? (characteristic.descriptors ?? []) : []
    }

    private func presentationDescription(of characteristic: CBCharacteristic) async -> UInt16? {
        let descriptors = await discoverDescriptors(of: characteristic)
        guard
            let descriptor = descriptors.first(where: {
                BatteryService.isPresentationFormat(BLEUUID($0.uuid.uuidString))
            })
        else { return nil }
        guard let value = await readValue(of: descriptor) else { return nil }
        return BatteryLevelCharacteristic.presentationDescription(in: value)
    }

    private func readLevel(of characteristic: CBCharacteristic) async -> Data? {
        await withCheckedContinuation { continuation in
            guard park(.level(ObjectIdentifier(characteristic), continuation)) else {
                continuation.resume(returning: nil)
                return
            }
            peripheral.readValue(for: characteristic)
        }
    }

    private func readValue(of descriptor: CBDescriptor) async -> Data? {
        await withCheckedContinuation { continuation in
            guard park(.descriptorValue(ObjectIdentifier(descriptor), continuation)) else {
                continuation.resume(returning: nil)
                return
            }
            peripheral.readValue(for: descriptor)
        }
    }

    // MARK: - Delegate hooks

    /// A service's characteristics were discovered. Anything other than the parked
    /// service's answer belongs to nothing here and is ignored.
    func didDiscoverCharacteristics(of service: CBService, error: (any Error)?) {
        let id = ObjectIdentifier(service)
        lock.lock()
        guard case .characteristics(let parkedID, let continuation)? = parked, parkedID == id
        else {
            lock.unlock()
            return
        }
        parked = nil
        lock.unlock()
        continuation.resume(returning: error == nil)
    }

    func didDiscoverDescriptors(of characteristic: CBCharacteristic, error: (any Error)?) {
        let id = ObjectIdentifier(characteristic)
        lock.lock()
        guard case .descriptors(let parkedID, let continuation)? = parked, parkedID == id else {
            lock.unlock()
            return
        }
        parked = nil
        lock.unlock()
        continuation.resume(returning: error == nil)
    }

    /// A value arrived for a characteristic that is not the Studio one: in practice the
    /// answer to a Battery Level read. (The proxy can notify a half's level, but this
    /// app never subscribes to the battery characteristic's notifications — a level is
    /// read when asked for, never pushed — so anything arriving here other than a read's
    /// answer finds no parked step and is ignored.) Either way it never reaches the
    /// indication sequencer.
    func didUpdateValue(of characteristic: CBCharacteristic, error: (any Error)?) {
        let id = ObjectIdentifier(characteristic)
        lock.lock()
        guard case .level(let parkedID, let continuation)? = parked, parkedID == id else {
            lock.unlock()
            return
        }
        parked = nil
        lock.unlock()
        continuation.resume(returning: error == nil ? characteristic.value : nil)
    }

    func didUpdateValue(of descriptor: CBDescriptor, error: (any Error)?) {
        let id = ObjectIdentifier(descriptor)
        lock.lock()
        guard case .descriptorValue(let parkedID, let continuation)? = parked, parkedID == id else {
            lock.unlock()
            return
        }
        parked = nil
        lock.unlock()
        let value = error == nil ? descriptor.value as? Data : nil
        continuation.resume(returning: value)
    }

    /// The link is gone: nothing parked can be answered any more, so the step resolves
    /// as "nothing" rather than hanging the read-out on a keyboard that is no longer
    /// there.
    func close() {
        lock.lock()
        isClosed = true
        let stopped = parked
        parked = nil
        lock.unlock()

        switch stopped {
        case .characteristics(_, let continuation): continuation.resume(returning: false)
        case .descriptors(_, let continuation): continuation.resume(returning: false)
        case .level(_, let continuation): continuation.resume(returning: nil)
        case .descriptorValue(_, let continuation): continuation.resume(returning: nil)
        case nil: break
        }
    }

    // MARK: - Parking

    /// Parks the one outstanding step. False when the link is closed (the caller then
    /// answers "nothing" immediately) or when a step is somehow still parked — which
    /// cannot happen, because a read is serial and holds the ATT slot for its whole
    /// duration.
    private func park(_ step: Parked) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !isClosed, parked == nil else { return false }
        parked = step
        return true
    }

    private var hasClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isClosed
    }
}

// MARK: - What the session reads through

/// A live BLE link is the one `BatteryReadingSource` the app ships: the transport is
/// already the peripheral's delegate for the session's whole life, so battery is one
/// more thing it does on a link that exists — never a second connection.
extension BLETransport: BatteryReadingSource {
    /// Every Battery Service instance, read on the live link.
    ///
    /// `@MainActor` because the protocol is (the house pattern for OS drivers,
    /// `BLEDriving`/`SerialPortDriving`), and because CoreBluetooth's callbacks for this
    /// peripheral already arrive on the main queue: the read parks on continuations
    /// rather than blocking, so nothing here stalls the UI.
    @MainActor
    func readBatteryLevels() async -> [BatteryReading] {
        await batteryChannel.readAll()
    }
}
