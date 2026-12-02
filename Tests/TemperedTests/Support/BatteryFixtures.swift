import Foundation
import XCTest
@testable import Tempered

/// A `BatteryReadingSource` a test scripts: it answers with the readings it was
/// given and counts the times it was asked.
///
/// This is how the battery gate is proven without a radio, exactly as `FakeBLEDriver`
/// proves the scan and connect flows. Everything above the seam — when a read may
/// happen, what its answer means, what the Session section says — is the code the app
/// actually runs.
@MainActor
final class ScriptedBatterySource: BatteryReadingSource {
    /// What the next read answers. A test can change it between reads, the way a
    /// keyboard's battery does between two asks.
    var readings: [BatteryReading]

    /// How many times the link was asked. The number the never-connect-to-poll gate
    /// is asserted against.
    private(set) var readCount = 0

    init(_ readings: [BatteryReading] = []) {
        self.readings = readings
    }

    func readBatteryLevels() async -> [BatteryReading] {
        readCount += 1
        return readings
    }
}

/// A battery source whose read a test releases by hand: it counts the ask, reports
/// that it has started, and then waits.
///
/// The only way to prove what happens to an answer that lands *after* its session
/// ended — a link that died mid-read, or a session the user left — and to prove that
/// a second read is refused rather than queued behind the first.
@MainActor
final class SuspendedBatterySource: BatteryReadingSource {
    var readings: [BatteryReading]
    private(set) var readCount = 0

    private var startedWaiters: [CheckedContinuation<Void, Never>] = []
    private var release: CheckedContinuation<Void, Never>?

    init(_ readings: [BatteryReading] = []) {
        self.readings = readings
    }

    func readBatteryLevels() async -> [BatteryReading] {
        readCount += 1
        let waiters = startedWaiters
        startedWaiters = []
        for waiter in waiters { waiter.resume() }
        startedWaiters = []

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if release == nil {
                release = continuation
            } else {
                // A second read is never expected while one is parked; releasing it
                // immediately keeps a buggy caller from hanging the suite.
                continuation.resume()
            }
        }
        return readings
    }

    /// Waits until a read has begun and parked.
    func waitForReadToStart() async {
        if release != nil { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            startedWaiters.append(continuation)
        }
    }

    /// Lets the parked read answer.
    func releaseRead() {
        let continuation = release
        release = nil
        continuation?.resume()
    }
}

/// A link that carries Frames **and** a battery channel: what a BLE link is, with the
/// radio stubbed out.
///
/// The fake BLE driver hands one of these back from `connect`, so the session's whole
/// Bluetooth path — handshake, session state, the battery read-out — runs end to end
/// in a unit test. Frames go to the `Transport` underneath (a Synthetic Device), which
/// is what makes the handshake real; battery reads are the scripted part.
@MainActor
final class BatteryReportingTransport: Transport, BatteryReadingSource {
    private let inner: any Transport
    var readings: [BatteryReading]
    private(set) var readCount = 0

    init(_ inner: any Transport, readings: [BatteryReading] = []) {
        self.inner = inner
        self.readings = readings
    }

    // MARK: - Transport

    nonisolated var events: AsyncStream<TransportEvent> { inner.events }

    nonisolated func write(_ frame: [UInt8]) async throws {
        try await inner.write(frame)
    }

    // MARK: - BatteryReadingSource

    func readBatteryLevels() async -> [BatteryReading] {
        readCount += 1
        return readings
    }
}

/// The Temper after the ticket-05 flip, as the link reports it: this half's own level
/// and the proxy's characteristic for the other half.
enum BatteryFixtures {
    static func ownLevel(_ percent: Int?) -> BatteryReading {
        BatteryReading(
            channel: BatteryEnumeration.channels(from: [
                BatteryLevelCharacteristic(service: 0, index: 0)
            ])[0],
            percent: percent
        )
    }

    static func proxiedHalf(_ percent: Int?) -> BatteryReading {
        BatteryReading(
            channel: BatteryEnumeration.channels(from: [
                BatteryLevelCharacteristic(
                    service: 1,
                    index: 0,
                    presentationDescription: BatteryEnumeration.auxiliaryDescription
                )
            ])[0],
            percent: percent
        )
    }

    /// Both halves of a split keyboard's levels, in enumeration order.
    static func bothHalves(own: Int? = 87, other: Int? = 51) -> [BatteryReading] {
        let channels = BatteryEnumeration.channels(from: [
            BatteryLevelCharacteristic(service: 0, index: 0),
            BatteryLevelCharacteristic(
                service: 1,
                index: 0,
                presentationDescription: BatteryEnumeration.auxiliaryDescription
            ),
        ])
        return [
            BatteryReading(channel: channels[0], percent: own),
            BatteryReading(channel: channels[1], percent: other),
        ]
    }
}
