import SwiftProtobuf
import XCTest
@testable import Tempered

/// **Restore Stock Settings reports the truth** (v2 ticket 04).
///
/// The reset's acknowledgement is `no_response`: it says the firmware's handler ran and
/// nothing else. It is also the one thing a slow keyboard can fail to produce inside any
/// timeout. So the rail's verdict is read from the keyboard **afterwards**, and these
/// tests drive that through the code the app ships — the real `StudioClient` over a
/// scripted pipe or the real Synthetic Temper — rather than through a mock of the model.
///
/// The two hard harness rules are kept: nothing reads the checkout (no `FileManager`, no
/// `#filePath` — the app-hosted test bundle would trip the Documents-folder TCC prompt), and
/// nothing sleeps (a scripted transport answers when the test says so, and no deadline is
/// waited on).
@MainActor
final class ResetVerdictTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - The dedicated timeout

    /// The reset's budget is its own policy, and it is the spec's working number.
    ///
    /// The global `requestTimeout` is five seconds and sized for a healthy link's tens of
    /// milliseconds. A reset rewrites every editable subsystem's NVS, and a keyboard that
    /// takes seconds over it is working, not stalled — so the old five-second budget
    /// reported a successful reset as a failure (§ Open Question 3, working number 30 s).
    func testTheResetHasItsOwnGenerousTimeout() {
        let configuration = StudioClientConfiguration()

        XCTAssertEqual(
            configuration.resetSettingsTimeout,
            .seconds(30),
            "the v2 spec's working number for the reset, bounded by measurement on hardware"
        )
        XCTAssertGreaterThan(
            configuration.resetSettingsTimeout,
            configuration.requestTimeout,
            "the global timeout is not the reset's budget: that mismatch is the bug"
        )
    }

    /// `core.reset_settings` is armed with the reset's timeout, not the global one — proven
    /// where the client arms it, so no sleeping test is needed to show it.
    func testTheResetIsArmedWithItsOwnTimeoutNotTheGlobalOne() async throws {
        let transport = ScriptedTransport()
        let deadlines = ManualDeadlineScheduler()
        let client = StudioClient(
            transport: transport,
            deadlines: deadlines,
            configuration: .init(requestTimeout: .seconds(5))
        )
        try await handshake(client, on: transport)

        let reset = Task { try await client.restoreStockSettings() }
        await transport.waitForWrites(3)

        XCTAssertEqual(
            deadlines.armedTimeouts,
            [.seconds(30)],
            "the reset's deadline is its own 30 seconds, not the five-second global one"
        )

        let resetID = await transport.requestID(at: 2)
        try await transport.send(.noResponse(requestID: try XCTUnwrap(resetID)))
        try await reset.value
        XCTAssertEqual(deadlines.armedCount, 0, "an acknowledged reset keeps no deadline")
    }

    // MARK: - The read-back, and the verdict it settles

    /// A clean read-back of a Temper: every document answered, and nothing is unsaved.
    private func cleanReadBack() -> StockSettingsReadBack {
        StockSettingsReadBack(documents: [
            .init(kind: .keymap, answer: .reported("7 layers of 36 keys"), reportsUnsavedChanges: false),
            .init(kind: .physicalLayouts, answer: .reported("1 reported, 0 active"), reportsUnsavedChanges: false),
            .init(kind: .combos, answer: .reported("0 of 32 slots in use"), reportsUnsavedChanges: false),
            .init(kind: .behaviours, answer: .reported("0 of 12 slots claimed"), reportsUnsavedChanges: false),
        ])
    }

    /// The acknowledgement landed and the read-back agrees: restored. The ack alone never
    /// settles it — that is the bug — but an ack plus a clean read-back does.
    func testAnAcknowledgedResetWhoseReadBackIsCleanIsRestored() {
        XCTAssertEqual(cleanReadBack().verdict(ack: .acknowledged), .restored)
    }

    /// The read-back is the verdict: the keyboard said it restored its Stock Settings, and
    /// then contradicts the reset's own contract (a reset writes to NVS, so nothing may be
    /// left unsaved). A reset that did not happen is never called a success.
    func testAReadBackThatStillReportsUnsavedChangesIsNotRestored() throws {
        var readBack = cleanReadBack()
        readBack = StockSettingsReadBack(documents: readBack.documents.map { document in
            document.kind == .keymap
                ? .init(kind: .keymap, answer: document.answer, reportsUnsavedChanges: true)
                : document
        })

        guard case .notRestored(let headline, let detail) = readBack.verdict(ack: .acknowledged) else {
            return XCTFail("a keyboard that still reports unsaved changes did not restore")
        }
        XCTAssertEqual(headline, "Stock Settings were not restored.")
        XCTAssertTrue(detail.contains("the keymap"), detail)
        XCTAssertTrue(detail.contains("unsaved changes"), detail)
    }

    /// A refusal is the keyboard's own answer, in its own words — and it costs no read-back,
    /// because a refused reset changed nothing to read.
    func testARefusedResetIsReportedInTheKeyboardsOwnWords() {
        guard case .notRestored(let headline, let detail) = cleanReadBack().verdict(
            ack: .refused(.unlockRequired)
        ) else {
            return XCTFail("a refused reset is not restored")
        }
        XCTAssertEqual(headline, "Stock Settings were not restored.")
        XCTAssertEqual(
            detail,
            StudioError.unlockRequired.userFacing(.action("restore its Stock Settings")),
            "the refusal's own sentence, the same one every other reader of it uses"
        )
    }

    /// Criterion 4: a link death after an acknowledged reset no longer paints "not restored"
    /// over a reset that happened. The reset stands as the keyboard acknowledged it; what the
    /// keyboard holds now is what is unverified, and the report says exactly that.
    func testALinkDeathAfterAnAcknowledgedResetIsUnverifiedRatherThanAFailure() {
        let readBack = StockSettingsReadBack(documents: [
            .init(kind: .keymap, answer: .failed(.transportClosed), reportsUnsavedChanges: false),
            .init(kind: .physicalLayouts, answer: .failed(.transportClosed), reportsUnsavedChanges: false),
        ])

        guard case .acceptedUnread(let detail) = readBack.verdict(ack: .acknowledged) else {
            return XCTFail("an acknowledged reset followed by a dead link is not a failure of the reset")
        }
        XCTAssertTrue(detail.contains("accepted"), detail)
        XCTAssertTrue(detail.contains("reconnect"), "and it points at the way to find out: \(detail)")
    }

    /// The other error direction, and the one the ACKNOWLEDGED case already handled: a reply
    /// that never arrived **and** a read-back that failed is no evidence either way. It is not
    /// restored — nothing proved that — but it is not a failure either (spec user story 44: "a
    /// reset that happened is never called a failure"). A slow keyboard can fail to acknowledge
    /// inside any timeout, and a link that died took the read-back with it, so neither fact says
    /// the reset did not run. The rail shows `.unverified`, and never the not-restored headline.
    func testALinkDeathWithNoAcknowledgementIsNotReportedAsRestored() {
        let readBack = StockSettingsReadBack(documents: [
            .init(kind: .keymap, answer: .failed(.transportClosed), reportsUnsavedChanges: false),
        ])

        guard case .unsettled(let detail) = readBack.verdict(ack: .noAnswer(.transportClosed)) else {
            return XCTFail("nothing confirmed this reset, so it is not restored — and it is not a failure either")
        }
        XCTAssertTrue(detail.contains("no evidence"), detail)
        XCTAssertTrue(detail.contains("none that it did not"), "and it does not claim the reset failed: \(detail)")
        XCTAssertFalse(detail.contains(StockSettingsResetVerdict.notRestoredHeadline), detail)

        // The verdict, rendered: the rail's own colour for "neither verified nor failed", and
        // a headline that does not say the Stock Settings were not restored.
        let report = DocumentRailReport.stockSettings(
            readBack.verdict(ack: .noAnswer(.transportClosed)),
            deviceName: "RanTemper",
            readBack: readBack
        )
        XCTAssertEqual(report.verdict, .unverified)
        XCTAssertNotEqual(report.headline, StockSettingsResetVerdict.notRestoredHeadline)
        XCTAssertEqual(
            report.headline,
            "Tempered could not tell whether RanTemper restored its Stock Settings."
        )
        XCTAssertEqual(report.lines.first, detail, "the detail rides under the headline")
        XCTAssertTrue(report.lines.contains { $0.contains("could not be re-read") }, "\(report.lines)")
    }

    /// The specific mapping this ticket's reopen turned on: the acknowledgement's presence
    /// alone must not decide whether an unprovable reset is called a failure. Both
    /// unacknowledged-but-unreadable and acknowledged-but-unreadable are `.unverified`; only a
    /// read-back that *contradicts* the reset is not-restored.
    func testAnUnreadableResetIsUnverifiedWhetherOrNotItWasAcknowledged() {
        let failed = StockSettingsReadBack(documents: [
            .init(kind: .keymap, answer: .failed(.timedOut(after: .seconds(1))), reportsUnsavedChanges: false),
        ])

        for ack in [StockSettingsResetAck.acknowledged, .noAnswer(.timedOut(after: .seconds(30)))] {
            let verdict = failed.verdict(ack: ack)
            switch verdict {
            case .acceptedUnread, .unsettled: break
            case .restored, .notRestored:
                XCTFail("\(ack) with a failed read-back is unverified, not \(verdict)")
            }
            XCTAssertEqual(verdict.didChangeKeyboard, true, "the keyboard may have moved, so every route re-reads")
            let report = DocumentRailReport.stockSettings(verdict, deviceName: "RanTemper", readBack: failed)
            XCTAssertEqual(report.verdict, .unverified, "\(ack)")
            XCTAssertNotEqual(report.headline, StockSettingsResetVerdict.notRestoredHeadline, "\(ack)")
        }
    }

    /// The late-ack case: the acknowledgement never arrived, and the keyboard's own read-back
    /// says the reset landed. A reset that happened is not called a failure because its ack
    /// was slow.
    func testASlowAckReplacedByACleanReadBackIsStillRestored() {
        XCTAssertEqual(cleanReadBack().verdict(ack: .noAnswer(.timedOut(after: .seconds(30)))), .restored)
    }

    /// A stock keyboard has no combos and no runtime-behaviour pool, and `RPC_NOT_FOUND` is
    /// this firmware's answer, not a failure of the reset.
    func testAFirmwareWithoutTheForkPoolsStillReadsBackClean() {
        let readBack = StockSettingsReadBack(documents: [
            .init(kind: .keymap, answer: .reported("3 layers of 42 keys"), reportsUnsavedChanges: false),
            .init(kind: .physicalLayouts, answer: .reported("1 reported, 0 active"), reportsUnsavedChanges: false),
            .init(kind: .combos, answer: .notImplemented("this keyboard has no combos"), reportsUnsavedChanges: false),
            .init(kind: .behaviours, answer: .notImplemented("this keyboard has no runtime-behaviour pool"), reportsUnsavedChanges: false),
        ])

        XCTAssertEqual(readBack.verdict(ack: .acknowledged), .restored)
    }

    /// Only a landed (or unprovable) reset asks the caller to re-read every route: a refusal ran
    /// nothing.
    func testOnlyALandedResetChangesTheKeyboard() {
        XCTAssertTrue(StockSettingsResetVerdict.restored.didChangeKeyboard)
        XCTAssertTrue(StockSettingsResetVerdict.acceptedUnread(detail: "…").didChangeKeyboard)
        XCTAssertTrue(
            StockSettingsResetVerdict.unsettled(detail: "…").didChangeKeyboard,
            "an unacknowledged, unreadable reset may still have run, so the routes are re-read"
        )
        XCTAssertFalse(
            StockSettingsResetVerdict.notRestored(headline: "…", detail: "…").didChangeKeyboard
        )
        XCTAssertTrue(StockSettingsResetAck.acknowledged.isAcknowledged)
        XCTAssertFalse(StockSettingsResetAck.refused(.generic).isAcknowledged)
        XCTAssertFalse(
            StockSettingsResetAck.noAnswer(.timedOut(after: .seconds(30))).isAcknowledged
        )
    }

    // MARK: - Reading the keyboard back

    /// The read-back is the documents the rail's report has to name, read from the real
    /// Synthetic Temper through the real client — after an edit, and after the reset.
    func testTheReadBackNamesEveryDocumentItReRead() async throws {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        _ = try await harness.client.setLayerBinding(
            layerID: 0,
            keyPosition: 30,
            binding: TemperBinding.kp(.escape).proto
        )

        let beforeReset = await StockSettingsReadBack.read(using: harness.client)
        XCTAssertEqual(
            beforeReset.documents.map(\.kind),
            [.keymap, .physicalLayouts, .combos, .behaviours],
            "the keymap first, then every document that depends on it"
        )
        XCTAssertEqual(
            beforeReset.documents.first?.reportsUnsavedChanges,
            true,
            "the edit is in RAM, not NVS — the keyboard says so"
        )

        _ = try await harness.client.request(.with { $0.core = .with { $0.resetSettings = true } })
        let afterReset = await StockSettingsReadBack.read(using: harness.client)

        XCTAssertFalse(afterReset.documents.contains { $0.hasFailure }, "every document answered")
        XCTAssertFalse(afterReset.documents.contains { $0.reportsUnsavedChanges })
        XCTAssertEqual(afterReset.verdict(ack: .acknowledged), .restored)

        // The report's evidence names each document: what it now says, one line each.
        let lines = afterReset.lines
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines.allSatisfy { $0.contains("re-read") }, lines.joined(separator: " | "))
        for subject in ["keymap", "Physical Layouts", "combo pool", "runtime-behaviour pool"] {
            XCTAssertTrue(lines.contains { $0.contains(subject) }, "\(subject): \(lines)")
        }
    }

    /// A firmware that never had the fork's pools answers `RPC_NOT_FOUND`, which is "this
    /// keyboard does not do that" — not a failed read-back.
    func testAFirmwareWithoutTheForkPoolsReadsBackWithTwoAbsences() async throws {
        let harness = SyntheticDeviceHarness(persona: .stockUpstream)
        try await harness.connect()

        let readBack = await StockSettingsReadBack.read(using: harness.client)

        XCTAssertFalse(readBack.documents.contains { $0.hasFailure }, readBack.lines.joined(separator: " | "))
        guard readBack.documents.count == 4 else { return XCTFail("four documents: \(readBack.documents)") }
        for document in readBack.documents.prefix(2) {
            XCTAssertFalse(document.summary.isEmpty, "\(document.kind) answered: \(document.answer)")
            guard case .reported = document.answer else {
                return XCTFail("\(document.kind) should have reported its state, got \(document.answer)")
            }
        }
        XCTAssertEqual(
            readBack.documents[2].answer,
            .notImplemented("this keyboard has no combos"),
            "a stock keyboard has no combos subsystem, and RPC_NOT_FOUND is its answer"
        )
        XCTAssertEqual(
            readBack.documents[3].answer,
            .notImplemented("this keyboard has no runtime-behaviour pool")
        )
        XCTAssertEqual(readBack.verdict(ack: .acknowledged), .restored)
    }

    // MARK: - The rail's verdict

    /// Criterion 2 at the control a person presses: the reset is reported from the read-back,
    /// and the report says which documents were re-read.
    func testTheRailReportsTheResetFromWhatTheKeyboardSaysAfterwards() async throws {
        let session = EditorSession()
        await session.startDemo(.temper)
        let client = try XCTUnwrap(session.studioClient)

        // An edit in RAM, which a reset has to take away — and which the read-back sees.
        _ = try await client.setLayerBinding(
            layerID: 0,
            keyPosition: 5,
            binding: KeymapArchiveFixtures.keyPress.bindingValue.proto
        )

        let model = DocumentRailModel(files: ScriptedPanels())
        let changed = await model.restoreStockSettings(using: client, deviceName: session.deviceName)

        XCTAssertTrue(changed, "a reset the keyboard accepted means every route re-reads")
        let report = try XCTUnwrap(model.report)
        XCTAssertEqual(report.verdict, .done)
        XCTAssertEqual(report.headline, "RanTemper is back to its Stock Settings.")

        // Which documents were re-read — the keymap and each dependent document, one line
        // each — and what each of them now says.
        let evidence = Array(report.lines.suffix(4))
        XCTAssertEqual(evidence.count, 4, report.lines.joined(separator: " | "))
        for subject in ["keymap", "Physical Layouts", "combo pool", "runtime-behaviour pool"] {
            XCTAssertTrue(
                evidence.contains { $0.contains(subject) && $0.contains("re-read") },
                "\(subject) is named as re-read: \(evidence)"
            )
        }
        XCTAssertTrue(
            evidence.allSatisfy { $0.contains("nothing is unsaved") },
            "and the keyboard's own word says no subsystem is left pending: \(evidence)"
        )
    }

    /// Criterion 5, first half: **the control state makes the race impossible**. While a verb
    /// is in flight the Reset control cannot raise its confirmation, so there is no sheet to
    /// confirm and no reset that could be asked for and silently not run.
    func testTheResetConfirmationCannotBeRaisedWhileAVerbIsBusy() async throws {
        let panels = ScriptedPanels()
        let model = DocumentRailModel(files: panels)
        try await staleFailureOn(model, panels: panels)
        let busy = try await startParkedExport(on: model)

        model.confirmStockSettingsReset()

        XCTAssertFalse(model.isConfirmingReset, "no confirmation is raised while another verb runs")
        XCTAssertTrue(model.isExporting, "so the rail stays the export's, and no reset is asked for")

        busy.gate.release()
        _ = await busy.export.value
    }

    /// Criterion 5, second half — the backstop. Even a reset asked for directly (as a test, a
    /// keyboard shortcut or a future caller could) never starts while a verb is busy, writes no
    /// frame, and leaves **no verdict**: a reset that never started cannot leave one.
    func testAConfirmedResetThatCannotStartLeavesNoVerdictAndWritesNothing() async throws {
        let panels = ScriptedPanels()
        let model = DocumentRailModel(files: panels)
        try await staleFailureOn(model, panels: panels)
        let busy = try await startParkedExport(on: model)

        busy.counting.reset()
        let changed = await model.restoreStockSettings(
            using: busy.client,
            deviceName: TemperProfile.deviceName
        )

        XCTAssertFalse(changed, "a reset that cannot start changed nothing")
        XCTAssertNil(
            model.report,
            "and it leaves no verdict — not the export's old failure standing over it"
        )
        XCTAssertEqual(busy.counting.writeCount, 0, "and no reset frame reached the keyboard")
        XCTAssertFalse(model.isResetting, "nothing is in flight for a verb that never ran")

        busy.gate.release()
        _ = await busy.export.value
    }

    // MARK: - Scripted transports: the reset's timing and its read-back

    /// The slow ack: the keyboard takes longer than the **old** five-second global timeout to
    /// acknowledge, and is still well inside the reset's own budget. It is reported as restored.
    func testASlowAckIsReportedAsRestoredNotAsAFailure() async throws {
        let fixture = try await scriptedResetFixture()
        try await edit(fixture.client)
        let model = DocumentRailModel(files: ScriptedPanels())

        let reset = Task {
            await model.restoreStockSettings(using: fixture.client, deviceName: TemperProfile.deviceName)
        }
        await expectEventually("the reset's acknowledgement to be parked") {
            fixture.deferred.deferredCount == 1
        }
        XCTAssertEqual(
            fixture.deadlines.armedTimeouts,
            [.seconds(30)],
            "the wait is the reset's own, so a slow keyboard is never a timeout"
        )

        fixture.deferred.release()
        let changed = await reset.value

        XCTAssertTrue(changed)
        XCTAssertEqual(model.report?.verdict, .done, "\(String(describing: model.report))")
        XCTAssertEqual(model.report?.headline, "RanTemper is back to its Stock Settings.")
        XCTAssertTrue(
            model.report?.lines.contains { $0.contains("keymap") && $0.contains("nothing is unsaved") } ?? false,
            "\(model.report?.lines ?? [])"
        )
    }

    /// The late ack: the keyboard never answers inside its budget, and the read-back is what
    /// says the reset landed. The acknowledgement then arrives too late for a request nobody is
    /// waiting on — and a reset that happened is not called a failure.
    func testAnAckThatArrivesAfterTheTimeoutStillReadsBackAsRestored() async throws {
        let fixture = try await scriptedResetFixture()
        try await edit(fixture.client)
        let model = DocumentRailModel(files: ScriptedPanels())

        let reset = Task {
            await model.restoreStockSettings(using: fixture.client, deviceName: TemperProfile.deviceName)
        }
        await expectEventually("the reset's acknowledgement to be parked") {
            fixture.deferred.deferredCount == 1
        }

        // The keyboard went quiet past its budget: the client abandons the request and reads
        // the keyboard back instead.
        await fixture.deadlines.fireAll()
        let changed = await reset.value

        XCTAssertTrue(changed, "the read-back found the reset landed")
        XCTAssertEqual(model.report?.verdict, .done, "\(String(describing: model.report))")
        XCTAssertEqual(model.report?.headline, "RanTemper is back to its Stock Settings.")
        XCTAssertTrue(
            model.report?.lines.contains { $0.contains("keymap was re-read") } ?? false,
            "the verdict rests on a read-back that really ran after the abandoned request: \(model.report?.lines ?? [])"
        )

        // The acknowledgement finally arrives, for a request already abandoned: it is dropped,
        // and it changes nothing on screen.
        let settled = model.report
        fixture.deferred.release()
        await expectEventually("the late acknowledgement to be delivered") {
            fixture.deferred.deferredCount == 0
        }
        XCTAssertEqual(model.report, settled, "a late ack neither rescues nor rewrites the verdict")
    }

    /// The read-back mismatch: the keyboard accepted the reset, and then contradicts the reset's
    /// own contract — its keymap still reports unsaved changes, so its RAM is not the Stock
    /// Settings a reset writes to NVS. A reset that did not happen is never called a success.
    func testAReadBackThatStillReportsUnsavedChangesIsReportedAsNotRestored() async throws {
        let device = SyntheticDeviceSession(persona: .temper)
        let deferred = DeferredReplyTransport(wrapping: device.clientTransport) {
            $0.isResetAcknowledgement
        }
        let scripted = InterceptingTransport(wrapping: deferred) { request in
            guard request.isKeymapUnsavedChangesCheck else { return nil }
            return StudioReply.keymap(request.requestID, .with { $0.checkUnsavedChanges = true })
        }
        let client = StudioClient(transport: scripted)
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        try await edit(client)
        let model = DocumentRailModel(files: ScriptedPanels())

        let reset = Task {
            await model.restoreStockSettings(using: client, deviceName: TemperProfile.deviceName)
        }
        await expectEventually("the reset's acknowledgement to be parked") {
            deferred.deferredCount == 1
        }
        deferred.release()
        let changed = await reset.value

        XCTAssertTrue(changed, "the keyboard acknowledged, so the caller re-reads every route")
        let report = try XCTUnwrap(model.report)
        XCTAssertEqual(report.verdict, .refused)
        XCTAssertEqual(report.headline, "Stock Settings were not restored.")
        XCTAssertTrue(
            report.lines.first?.contains("still reports unsaved changes") ?? false,
            "\(report.lines)"
        )
        XCTAssertTrue(
            report.lines.contains { $0.contains("keymap") && $0.contains("still reports unsaved changes") },
            "and the read-back's own evidence says which document contradicted it: \(report.lines)"
        )
    }

    /// Criterion 4: a link death **after** a completed reset no longer paints "not restored" over
    /// a reset that happened. The reset stands as the keyboard acknowledged it; what the keyboard
    /// holds now is unverified, and the session's reconnect path is its own.
    ///
    /// A **separate name from the value-level test above**, not an overload of it: Swift treats a
    /// duplicated `func test…` name as an `async`/`throws` overload and says nothing, while XCTest
    /// keys a class's children by test name — so the two share one identifier, only one of them is
    /// addressable by name, and the scripted case is pinned by nothing a name-based selection or a
    /// results scan can reach. `scripts/lint.sh` fails on any duplicated test name in a class for
    /// exactly this reason.
    func testALinkDeathAfterAnAcknowledgedResetIsUnverifiedThroughTheRail() async throws {
        let acknowledged = TestFlag()
        let device = SyntheticDeviceSession(persona: .temper)
        let deferred = DeferredReplyTransport(wrapping: device.clientTransport) { response in
            if response.isResetAcknowledgement {
                acknowledged.set()
                return true
            }
            // After the ack, the read-back's first read is parked too, so the link can die with
            // the read-back provably in flight.
            return acknowledged.isSet && response.isKeymapDocumentReply
        }
        let client = StudioClient(transport: deferred)
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        try await edit(client)
        let model = DocumentRailModel(files: ScriptedPanels())

        let reset = Task {
            await model.restoreStockSettings(using: client, deviceName: TemperProfile.deviceName)
        }
        await expectEventually("the reset's acknowledgement to be parked") {
            deferred.deferredCount == 1
        }
        deferred.release()
        await expectEventually("the read-back's keymap read to be parked") {
            deferred.deferredCount == 1
        }

        // The keyboard accepted the reset, and then the link went.
        device.disconnect(.linkLost)
        deferred.release()
        let changed = await reset.value

        XCTAssertTrue(changed, "an acknowledged reset moved the keyboard, so every route re-reads")
        let report = try XCTUnwrap(model.report)
        XCTAssertEqual(report.verdict, .unverified, "not a failure: the keyboard accepted the reset")
        XCTAssertNotEqual(
            report.headline,
            "Stock Settings were not restored.",
            "a reset that happened is never called a failure"
        )
        XCTAssertTrue(report.headline.contains("could not read it back"), report.headline)
        XCTAssertTrue(report.lines.first?.contains("reconnect") ?? false, "\(report.lines)")
        XCTAssertTrue(
            report.lines.contains { $0.contains("The keymap could not be re-read") },
            "the read-back really was attempted and really failed: \(report.lines)"
        )

        let state = await client.currentConnectionState()
        XCTAssertEqual(
            state,
            .disconnected(.linkLost),
            "and the reconnect path is the session's own, untouched by the verdict"
        )
    }

    // MARK: - Fixtures

    /// Puts a failure on the rail, as a failed export would — the state the stale-report race
    /// used to leave standing over a reset that never ran.
    private func staleFailureOn(_ model: DocumentRailModel, panels: ScriptedPanels) async throws {
        let earlier = SyntheticDeviceSession(persona: .temper)
        let earlierClient = StudioClient(transport: earlier.clientTransport)
        _ = try await earlierClient.getDeviceInfo()
        _ = try await earlierClient.getLockState()

        panels.writesFail = true
        _ = await model.export(using: earlierClient, deviceName: TemperProfile.deviceName)
        XCTAssertEqual(model.report?.verdict, .refused)
    }

    /// An export genuinely in flight on `model`: its `keymap.get_keymap` is parked at the gate,
    /// and the client counts every frame so a test can say what did *not* go on the wire.
    private func startParkedExport(
        on model: DocumentRailModel
    ) async throws -> (
        device: SyntheticDeviceSession,
        gate: HoldingTransport,
        counting: CountingTransport,
        client: StudioClient,
        export: Task<Bool, Never>
    ) {
        let device = SyntheticDeviceSession(persona: .temper)
        let gate = HoldingTransport(wrapping: device.clientTransport, holding: { $0.isGetKeymap })
        let counting = CountingTransport(wrapping: gate)
        let client = StudioClient(transport: counting)
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()

        let export = Task { await model.export(using: client, deviceName: TemperProfile.deviceName) }
        await expectEventually("the export's keymap read to be parked") { gate.heldCount == 1 }
        XCTAssertTrue(model.isExporting)

        return (device, gate, counting, client, export)
    }

    /// A Synthetic Temper behind a pipe that parks `core.reset_settings`'s acknowledgement.
    private struct ScriptedResetFixture {
        let device: SyntheticDeviceSession
        let deferred: DeferredReplyTransport
        let deadlines: ManualDeadlineScheduler
        let client: StudioClient
    }

    private func scriptedResetFixture() async throws -> ScriptedResetFixture {
        let device = SyntheticDeviceSession(persona: .temper)
        let deferred = DeferredReplyTransport(wrapping: device.clientTransport) {
            $0.isResetAcknowledgement
        }
        let deadlines = ManualDeadlineScheduler()
        let client = StudioClient(transport: deferred, deadlines: deadlines)
        _ = try await client.getDeviceInfo()
        _ = try await client.getLockState()
        return ScriptedResetFixture(
            device: device,
            deferred: deferred,
            deadlines: deadlines,
            client: client
        )
    }

    /// One binding edit, so the reset has something to take away and the keyboard has something
    /// unsaved before it.
    private func edit(_ client: StudioClient) async throws {
        _ = try await client.setLayerBinding(
            layerID: 0,
            keyPosition: 5,
            binding: KeymapArchiveFixtures.keyPress.bindingValue.proto
        )
    }

    // MARK: - Fixtures

    /// The native panels, scripted: it writes what it is handed, or fails on request, and
    /// never touches the filesystem.
    @MainActor
    private final class ScriptedPanels: KeymapArchiveFileIO {
        var writesFail = false

        func write(
            _ data: Data,
            suggestedFilename: String,
            fileExtension: String
        ) async -> KeymapArchiveFileOutcome {
            guard !writesFail else {
                return .failed("The document could not be written: the disk is full.")
            }
            return .file(name: suggestedFilename, data: data)
        }

        func read(fileExtension: String) async -> KeymapArchiveFileOutcome {
            .cancelled
        }
    }

    /// The handshake any session runs before it writes: the keyboard's name, and the lock
    /// state the client's write gate needs before a reset may become a frame.
    private func handshake(_ client: StudioClient, on transport: ScriptedTransport) async throws {
        let info = Task { try await client.getDeviceInfo() }
        await transport.waitForWrites(1)
        let infoID = await transport.requestID(at: 0)
        try await transport.send(
            .deviceInfo(requestID: try XCTUnwrap(infoID), name: TemperProfile.deviceName)
        )
        _ = try await info.value

        let lock = Task { try await client.getLockState() }
        await transport.waitForWrites(2)
        let lockID = await transport.requestID(at: 1)
        try await transport.send(
            .lockState(requestID: try XCTUnwrap(lockID), state: .zmkStudioCoreLockStateUnlocked)
        )
        _ = try await lock.value
    }
}
