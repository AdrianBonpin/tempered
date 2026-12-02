import XCTest
@testable import Tempered

/// The battery read-out's state machine: when a read may happen, one read at a time,
/// and what an answer means once it lands.
///
/// A collaborator of the session rather than a view's state, so these are the rules
/// the app runs (`BatteryReadout`), with a scripted source where the radio would be.
/// The never-connect-to-poll half of the ticket lives in `BatterySessionTests`, where
/// a real session is driven over a fake radio.
@MainActor
final class BatteryReadoutTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Criterion 5: no session, no read

    func testAReadoutWithNoSessionShowsNothingAndNeverReads() async {
        let source = ScriptedBatterySource(BatteryFixtures.bothHalves())
        let readout = BatteryReadout()

        XCTAssertEqual(readout.report, .notShown)
        XCTAssertFalse(readout.isShown)
        XCTAssertEqual(readout.session, .none)

        await readout.read()

        XCTAssertEqual(source.readCount, 0, "nothing connected means nothing to ask")
        XCTAssertEqual(readout.report, .notShown)
    }

    /// The link is a Synthetic Device: Demo Mode must not pretend to have a battery,
    /// so no read is even attempted.
    func testASyntheticDeviceNeverReadsAndShowsNothing() async {
        let source = ScriptedBatterySource(BatteryFixtures.bothHalves())
        let readout = BatteryReadout()

        readout.attach(.synthetic, source: source)
        await readout.read()

        XCTAssertEqual(source.readCount, 0)
        XCTAssertEqual(readout.report, .notShown)
    }

    /// A serial session names its absence and never touches the source — the gate is
    /// checked before the read, so a cable cannot produce a percentage.
    func testASerialSessionNamesItsAbsenceWithoutEverReading() async {
        let source = ScriptedBatterySource(BatteryFixtures.bothHalves())
        let readout = BatteryReadout()

        readout.attach(.serial, source: source)
        await readout.read()

        XCTAssertEqual(source.readCount, 0)
        XCTAssertEqual(readout.report, .noChannel(.noChannelOverThisConnection))
        XCTAssertEqual(readout.report.absenceMessage, "No battery channel over this connection")
        XCTAssertFalse(readout.canRead, "a cable gets no Refresh control: there is nothing to read")
    }

    // MARK: - Criterion 1: a live session reads, on demand

    /// Becoming live is the one demand a session makes for itself: the Session
    /// section is on screen and would otherwise show nothing for the whole session.
    /// One read — not a poll.
    func testALiveBLESessionReadsOnceWhenItAttaches() async {
        let source = ScriptedBatterySource(BatteryFixtures.bothHalves())
        let readout = BatteryReadout()

        readout.attach(.bluetooth, source: source)
        XCTAssertEqual(readout.report, .notReadYet, "nothing is claimed before the answer lands")

        await expectEventually("the first read to land") { readout.report.levels.count == 2 }

        XCTAssertEqual(source.readCount, 1)
        XCTAssertTrue(readout.canRead, "a live Bluetooth session with a channel can be asked again")
        XCTAssertEqual(readout.report.levels.map(\.label), ["This keyboard", "Other half"])
        XCTAssertEqual(readout.report.levels.map(\.levelText), ["87%", "51%"])
        XCTAssertFalse(readout.isReading)
    }

    /// Asking again is the user's demand — the Refresh control — and it is the only
    /// other read a session ever does.
    func testAskingAgainIsTheOnlyOtherReadAndReplacesTheAnswer() async {
        let source = ScriptedBatterySource(BatteryFixtures.bothHalves(own: 87, other: 51))
        let readout = BatteryReadout()

        readout.attach(.bluetooth, source: source)
        await expectEventually("the first read to land") { readout.report.levels.count == 2 }

        source.readings = BatteryFixtures.bothHalves(own: 86, other: 50)
        await readout.read()

        XCTAssertEqual(source.readCount, 2)
        XCTAssertEqual(readout.report.levels.map(\.levelText), ["86%", "50%"])
    }

    /// A keyboard that serves no Battery Service: the honest absence, not an empty
    /// list and not a spinner.
    func testAFirmwareThatServesNoBatteryReadsAsAbsence() async {
        let readout = BatteryReadout()

        readout.attach(.bluetooth, source: ScriptedBatterySource([]))
        await expectEventually("the read to land") { readout.report.absenceMessage != nil }

        XCTAssertEqual(readout.report, .noChannel(.notReportedByThisFirmware))
        XCTAssertEqual(readout.report.absenceMessage, "Battery not reported by this firmware")
    }

    /// A 0% from the link reaches the read-out as the ambiguous reading, not as a
    /// bare zero — the verdict is decided by the report, not by the view.
    func testAZeroFromTheLinkArrivesAmbiguous() async {
        let readout = BatteryReadout()

        readout.attach(.bluetooth, source: ScriptedBatterySource(BatteryFixtures.bothHalves(own: 0)))
        await expectEventually("the read to land") { !readout.report.levels.isEmpty }

        XCTAssertEqual(readout.report.levels[0].levelText, "0%")
        XCTAssertTrue(readout.report.levels[0].isAmbiguous)
    }

    // MARK: - One read at a time

    /// A read that is in flight is not joined and not queued: a second ask is
    /// refused. Two ATT reads at once is exactly what the wire discipline rules out.
    func testASecondReadIsRefusedWhileOneIsInFlight() async {
        let source = SuspendedBatterySource(BatteryFixtures.bothHalves())
        let readout = BatteryReadout()

        readout.attach(.bluetooth, source: source)
        await source.waitForReadToStart()
        XCTAssertTrue(readout.isReading)

        await readout.read()
        XCTAssertEqual(source.readCount, 1, "the second ask is refused, not queued")

        source.releaseRead()
        await expectEventually("the parked read to land") { readout.report.levels.count == 2 }
        XCTAssertFalse(readout.isReading)
        XCTAssertEqual(source.readCount, 1)
    }

    // MARK: - An answer that outlives its session

    /// The session can end while the read is in flight — the link dies, or the user
    /// leaves. The answer then describes a keyboard that is gone, and publishing it
    /// would put a level on a screen that is not connected to anything.
    func testAReadThatOutlivesItsSessionPublishesNothing() async {
        let source = SuspendedBatterySource(BatteryFixtures.bothHalves())
        let readout = BatteryReadout()

        readout.attach(.bluetooth, source: source)
        await source.waitForReadToStart()

        readout.detach()
        XCTAssertEqual(readout.report, .notShown)
        XCTAssertEqual(readout.session, .none)

        source.releaseRead()
        try? await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(readout.report, .notShown, "a dead session never gets a late level")
        XCTAssertFalse(readout.isReading)

        await readout.read()
        XCTAssertEqual(source.readCount, 1, "and nothing asks the dead link again")
    }

    /// A new session replaces the old one completely: the previous keyboard's level
    /// must not be inherited while the new read is still in flight.
    func testANewSessionDoesNotInheritThePreviousLevel() async {
        let readout = BatteryReadout()

        readout.attach(.bluetooth, source: ScriptedBatterySource(BatteryFixtures.bothHalves(own: 87)))
        await expectEventually("the first session's read") { readout.report.levels.count == 2 }

        let second = SuspendedBatterySource(BatteryFixtures.bothHalves(own: 12))
        readout.attach(.bluetooth, source: second)

        XCTAssertEqual(readout.report, .notReadYet, "the old keyboard's 87% is not the new one's")

        await second.waitForReadToStart()
        second.releaseRead()
        await expectEventually("the new session's read") { readout.report.levels.first?.levelText == "12%" }
    }
}
