import XCTest
@testable import Tempered

/// What the Session section says about battery, as a verdict: the two honest
/// absences, the 0%-ambiguity, and the rule that a level which was never read is
/// never drawn as a number.
///
/// Pure, like the enumeration beside it — `BatteryReport` is what a BLE session's
/// readings mean, so the sentence a user reads is decided by a function a test can
/// call, not by a view's `if` ladder. The radio is absent, as it must be: this is
/// the ticket's seam 3 in the spec's list.
final class BatteryReportTests: XCTestCase {
    private let own = BatteryLevelCharacteristic(service: 0, index: 0)
    private let proxied = BatteryLevelCharacteristic(
        service: 1,
        index: 0,
        presentationDescription: BatteryEnumeration.auxiliaryDescription
    )

    private func channel(_ characteristic: BatteryLevelCharacteristic) -> BatteryChannel {
        XCTAssertEqual(BatteryEnumeration.channels(from: [characteristic]).count, 1)
        return BatteryEnumeration.channels(from: [characteristic])[0]
    }

    private func levels(_ readings: [BatteryReading]) -> [BatteryLevelReading] {
        guard case .levels(let levels) = BatteryReport.read(.bluetooth, readings) else {
            XCTFail("expected levels, got \(BatteryReport.read(.bluetooth, readings))")
            return []
        }
        return levels
    }

    // MARK: - Criterion 3: the two honest absences

    /// A keyboard whose firmware serves no Battery Service. Stock ZMK serves it by
    /// default, so this is the firmware that compiled it out (the Temper before
    /// ticket 05's flip) — and the app says exactly that instead of showing a blank
    /// or a spinner.
    func testAFirmwareThatServesNoBatterySaysSo() {
        let report = BatteryReport.read(.bluetooth, [])

        XCTAssertEqual(report, .noChannel(.notReportedByThisFirmware))
        XCTAssertEqual(
            BatteryAbsence.notReportedByThisFirmware.message,
            "Battery not reported by this firmware"
        )
    }

    /// A USB-serial session has no battery channel at all: the Studio link is a
    /// tty, and the Battery Service is a Bluetooth one. The absence is named rather
    /// than hidden, and it is a different sentence from the firmware's.
    func testASerialSessionNamesItsMissingChannel() {
        XCTAssertEqual(BatteryReport.idle(.serial), .noChannel(.noChannelOverThisConnection))
        XCTAssertEqual(
            BatteryAbsence.noChannelOverThisConnection.message,
            "No battery channel over this connection"
        )
        XCTAssertNotEqual(
            BatteryAbsence.noChannelOverThisConnection.message,
            BatteryAbsence.notReportedByThisFirmware.message,
            "two different absences must not read the same"
        )
    }

    /// A serial session cannot report a level even if something hands one over: the
    /// connection carries no battery channel, and a row claiming a percentage over a
    /// cable would be a lie about where the number came from.
    func testASerialSessionRefusesLevels() {
        let reading = BatteryReading(channel: channel(own), percent: 87)
        XCTAssertEqual(BatteryReport.read(.serial, [reading]), .noChannel(.noChannelOverThisConnection))
    }

    /// Nothing connected, and a Synthetic Device: no read-out at all. Demo Mode is
    /// banner-marked for a reason — a synthetic keyboard must not pretend to have a
    /// battery, which is the same rule that keeps the Keyboard Test out of demo.
    func testNoSessionAndASyntheticDeviceShowNothing() {
        XCTAssertEqual(BatteryReport.idle(.none), .notShown)
        XCTAssertEqual(BatteryReport.idle(.synthetic), .notShown)
        XCTAssertEqual(
            BatteryReport.read(.synthetic, [BatteryReading(channel: channel(own), percent: 42)]),
            .notShown
        )
        XCTAssertEqual(
            BatteryReport.read(.none, [BatteryReading(channel: channel(own), percent: 42)]),
            .notShown
        )
    }

    /// A live BLE session that has not been read yet is a state of its own: the
    /// read-out says nothing rather than "0%" or "not reported".
    func testALiveSessionThatHasNotBeenReadSaysSo() {
        XCTAssertEqual(BatteryReport.idle(.bluetooth), .notReadYet)
        XCTAssertNil(BatteryReport.idle(.bluetooth).absenceMessage)
    }

    // MARK: - Criterion 4: a reported 0% is ambiguous

    /// ZMK's central reports 0 for a half it has not heard from, so 0% cannot be
    /// rendered as a fact about charge. The ticket's sentence is shown with it.
    func testAZeroPercentIsAmbiguousRatherThanABareZero() {
        let readings = levels([
            BatteryReading(channel: channel(own), percent: 0),
        ])
        let reading = try? XCTUnwrap(readings.first)

        XCTAssertEqual(reading?.levelText, "0%")
        XCTAssertEqual(reading?.isAmbiguous, true)
        let note = reading?.ambiguityNote ?? ""
        XCTAssertTrue(note.contains("other half"), "the ambiguity names the other half: \(note)")
        XCTAssertTrue(note.contains("not connected"), "…and what it may mean: \(note)")
        XCTAssertTrue(
            reading?.spokenSummary.contains(note) == true,
            "a screen reader hears the ambiguity too, not a bare zero"
        )
    }

    /// A proxied half reporting 0 is the case the sentence exists for.
    func testAProxiedHalfAtZeroIsAmbiguousToo() {
        let readings = levels([
            BatteryReading(channel: channel(own), percent: 88),
            BatteryReading(channel: channel(proxied), percent: 0),
        ])

        XCTAssertEqual(readings.map(\.isAmbiguous), [false, true])
        XCTAssertNil(readings[0].ambiguityNote)
        XCTAssertTrue(readings[1].spokenSummary.contains("other half"))
    }

    // MARK: - A number, when there is one

    func testANonZeroLevelStatesTheNumberAndItsChannel() {
        let readings = levels([BatteryReading(channel: channel(own), percent: 87)])
        let reading = readings[0]

        XCTAssertEqual(reading.label, "This keyboard")
        XCTAssertEqual(reading.levelText, "87%")
        XCTAssertFalse(reading.isAmbiguous)
        XCTAssertNil(reading.ambiguityNote)
        XCTAssertEqual(reading.summary, "This keyboard: 87%")
    }

    /// "Not read" is not 0%: a value that could not be read must never be drawn as
    /// an empty battery (nor as an ambiguous one).
    func testAChannelThatCouldNotBeReadIsNotZero() {
        let readings = levels([BatteryReading(channel: channel(own), percent: nil)])
        let reading = readings[0]

        XCTAssertEqual(reading.levelText, "Not read")
        XCTAssertFalse(reading.isAmbiguous)
        XCTAssertNil(reading.ambiguityNote)
    }

    // MARK: - Criterion 2, at the report: one row per instance

    func testEveryInstanceGetsItsOwnRowInASettledOrder() {
        let readings = levels([
            BatteryReading(channel: channel(proxied), percent: 64),
            BatteryReading(channel: channel(own), percent: 97),
        ])

        XCTAssertEqual(readings.count, 2)
        XCTAssertEqual(readings.map(\.label), ["This keyboard", "Other half"])
        XCTAssertEqual(readings.map(\.levelText), ["97%", "64%"])
    }
}
