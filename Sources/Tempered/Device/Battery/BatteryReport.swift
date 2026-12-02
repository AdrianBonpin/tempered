import Foundation

/// Where a link's battery levels are read from.
///
/// The seam that keeps the radio out of every test ([ADR 0004]: battery is a
/// platform channel read outside the Studio protocol, so it degrades honestly or not
/// at all). The production conformance is `BLETransport`, which is the session's
/// peripheral delegate and therefore the only thing that may touch the link; a test
/// hands back a scripted conformance and exercises every decision above it —
/// gating, verdicts, copy — without a radio.
///
/// `@MainActor` for the same reason `BLEDriving` and `SerialPortDriving` are: the
/// session reads it from the main actor, and every implementation either owns a
/// CoreBluetooth delegate that already calls back on the main queue or is a test
/// double. The read itself is `async` all the way down, so awaiting it never blocks
/// the UI ("the UI never blocks on RPC I/O").
@MainActor
protocol BatteryReadingSource: AnyObject {
    /// Enumerates **every** Battery Service instance on this link and reads each
    /// one, in enumeration order.
    ///
    /// - Returns: one reading per instance, or an empty array when the link serves no
    ///   Battery Service at all. An empty array is a fact ("this firmware reports no
    ///   battery"), not an error — which is why the absence is a verdict and not a
    ///   thrown error.
    ///
    /// Called only for a live session, by `BatteryReadout`, which also guarantees one
    /// read at a time: a second read while one is in flight is refused rather than
    /// queued.
    func readBatteryLevels() async -> [BatteryReading]
}

/// One Battery Service instance and the level it reported.
///
/// `percent` is `nil` when the characteristic could not be read or did not carry a
/// valid level — deliberately distinct from `0`, because a failed read must never be
/// drawn as an empty battery.
struct BatteryReading: Equatable, Sendable {
    let channel: BatteryChannel
    let percent: Int?
}

/// What a session has, as far as battery is concerned.
///
/// A value, derived from the session's own state, so "may this be read, and what do
/// we say when it cannot" is one decision a test can call — rather than a ladder of
/// optionals spread over a view.
enum BatterySession: Equatable, Sendable {
    /// No session: the connect screen is showing.
    case none

    /// A Synthetic Device. Demo Mode must not pretend to have a battery, the same
    /// way it must not pretend to have a Keyboard Test.
    case synthetic

    /// A keyboard over Bluetooth LE: the only session that can report a level.
    case bluetooth

    /// A keyboard over USB CDC-ACM serial — a tty, with no Battery Service on it.
    case serial

    /// Whether a battery read may happen at all.
    var permitsRead: Bool { self == .bluetooth }
}

/// A reason the Session section has no level to show.
///
/// Two, because they are different facts and a person acts differently on each: the
/// keyboard's firmware does not serve the service (nothing to fix here, and stock ZMK
/// serves it by default), or this connection is not a Bluetooth one (plug in nothing,
/// and no amount of waiting will help). Both are *absence*, never an error.
enum BatteryAbsence: Equatable, Sendable {
    /// The link is a live BLE session and the keyboard serves no Battery Service —
    /// the Temper before ticket 05's config flip, or a firmware that compiled it out.
    case notReportedByThisFirmware

    /// The session is not a Bluetooth one (USB serial), so there is no Battery
    /// Service to ask.
    case noChannelOverThisConnection

    /// The sentence the Session section shows.
    var message: String {
        switch self {
        case .notReportedByThisFirmware: "Battery not reported by this firmware"
        case .noChannelOverThisConnection: "No battery channel over this connection"
        }
    }
}

/// One channel's row: its label and the level it reported.
struct BatteryLevelReading: Equatable, Identifiable, Sendable {
    let channel: BatteryChannel
    let percent: Int?

    var id: BatteryLevelCharacteristic { channel.id }

    /// The channel's name — "This keyboard", "Other half", "Battery 2".
    var label: String { channel.label }

    /// The number, or the honest absence of one.
    var levelText: String {
        guard let percent else { return "Not read" }
        return "\(percent)%"
    }

    /// Whether the number cannot be read as a fact about charge.
    ///
    /// 0% is the case: ZMK's central half reports 0 for a peripheral it has not heard
    /// from (`zmk_split_central_get_peripheral_battery_level` answers 0 for a half
    /// whose link is down), so the same byte means "the other half is off" and "this
    /// battery is empty". The app cannot tell them apart, so it says so instead of
    /// printing a bare `0%`.
    var isAmbiguous: Bool { percent == 0 }

    /// The sentence that resolves the ambiguity, `nil` when there is nothing to
    /// resolve.
    ///
    /// The wording is the ticket's: a reported 0% is shown with "other half not
    /// connected" rather than on its own. It is a hedge rather than a claim ("may"),
    /// because a lone 0% on a keyboard with no proxy is a flat battery and the app
    /// cannot prove which keyboard it is talking to.
    var ambiguityNote: String? {
        isAmbiguous ? "0% may mean the other half is not connected" : nil
    }

    /// The row in one line: its channel and its number.
    var summary: String { "\(label): \(levelText)" }

    /// The row for a screen reader: the same line, with the ambiguity spoken rather
    /// than left to colour or position (accessibility is part of correctness).
    var spokenSummary: String {
        guard let ambiguityNote else { return summary }
        return "\(summary). \(ambiguityNote)"
    }
}

/// The Session section's battery verdict: one of the honest absences, or one row per
/// Battery Service instance.
///
/// Built by a pure function of the session kind and the readings, so what a person
/// reads is decided here — and tested here — rather than in a view's `if` ladder.
enum BatteryReport: Equatable, Sendable {
    /// Nothing to show. No session, or a Synthetic Device: Demo Mode never reports a
    /// battery it does not have.
    case notShown

    /// Nothing to show, and why — the two honest absences.
    case noChannel(BatteryAbsence)

    /// A live BLE session that has not been read yet (or cannot be: its link has no
    /// reader). Distinct from "not reported", which is an answer.
    case notReadYet

    /// What the firmware serves: one row per instance, in enumeration order. Never
    /// empty — a read that found no instance is `.noChannel(.notReportedByThisFirmware)`.
    case levels([BatteryLevelReading])

    /// What to say before a read has happened — the state a session starts in.
    ///
    /// A serial session knows its answer without asking the link, which is why this
    /// is a verdict rather than a nil: the absence is a fact about the transport, not
    /// about a read.
    static func idle(_ session: BatterySession) -> BatteryReport {
        switch session {
        case .none, .synthetic: .notShown
        case .serial: .noChannel(.noChannelOverThisConnection)
        case .bluetooth: .notReadYet
        }
    }

    /// What one read means, for a session of this kind.
    ///
    /// The session kind is checked again here, and not out of politeness: a read can
    /// outlive the session it started in, and a level that arrived over a cable — or
    /// over nothing — must not be published as the keyboard's battery.
    static func read(_ session: BatterySession, _ readings: [BatteryReading]) -> BatteryReport {
        guard session.permitsRead else { return idle(session) }
        guard !readings.isEmpty else { return .noChannel(.notReportedByThisFirmware) }

        let levels = readings
            .sorted { left, right in
                let leftID = left.channel.characteristic
                let rightID = right.channel.characteristic
                return leftID.service == rightID.service
                    ? leftID.index < rightID.index
                    : leftID.service < rightID.service
            }
            .map { BatteryLevelReading(channel: $0.channel, percent: $0.percent) }
        return .levels(levels)
    }

    /// The absence's sentence, `nil` when the verdict is a level or nothing at all.
    var absenceMessage: String? {
        if case .noChannel(let absence) = self { return absence.message }
        return nil
    }

    /// The rows to draw, empty for anything that is not a level.
    var levels: [BatteryLevelReading] {
        if case .levels(let levels) = self { return levels }
        return []
    }

    /// Whether the Session section has anything to draw for this verdict.
    var isShown: Bool { self != .notShown }
}
