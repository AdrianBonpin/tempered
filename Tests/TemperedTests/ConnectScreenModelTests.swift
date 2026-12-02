import XCTest
@testable import Tempered

/// Ticket 03's definition of done at the level the seam names: the section order
/// and the compact Demo card's states.
///
/// The connect screen is a view, and a view cannot be asserted without launching
/// the app — so what is assertable here is what the view is *told*: the rows in
/// their order, and the card's copy, picker, action and failure. The view renders
/// these values rather than repeating them, which is what makes a regression in
/// the order or a resurrected three-row persona list fail a unit test instead of
/// only a slow UI run. The screen's own appearance stays with
/// `AppShellUITests`.
final class ConnectScreenModelTests: XCTestCase {
    // MARK: - Criterion 1: Your Keyboard renders above Demo

    func testYourKeyboardRendersAboveDemo() {
        XCTAssertEqual(
            ConnectScreenLayout.sections(hasLinkFailure: false),
            [.yourKeyboard, .demo],
            "the app leads with the user's hardware; Demo is one click away, not in front"
        )
    }

    func testAFailedLinkRendersAboveBothSections() {
        // Criterion 4: a session that ended owes the reason at the top, above the
        // sections it is a statement about.
        XCTAssertEqual(
            ConnectScreenLayout.sections(hasLinkFailure: true),
            [.linkFailure, .yourKeyboard, .demo]
        )
    }

    func testTheScreenRendersEverySectionExactlyOnce() {
        for hasLinkFailure in [false, true] {
            let sections = ConnectScreenLayout.sections(hasLinkFailure: hasLinkFailure)
            XCTAssertEqual(
                Set(sections).count, sections.count,
                "a section must not render twice (hasLinkFailure: \(hasLinkFailure))"
            )
        }

        XCTAssertEqual(
            Set(ConnectScreenLayout.sections(hasLinkFailure: true)),
            Set(ConnectSection.allCases),
            "every section the screen knows how to render must be in the order"
        )
        XCTAssertEqual(ConnectSection.allCases.count, 3, "your keyboard, demo, and the failure banner")
    }

    // MARK: - Criterion 2: one compact card, personas behind a picker

    func testTheCardIsOneLineOfCopyRatherThanAPersonaList() {
        let copy = DemoCard.copy

        XCTAssertFalse(copy.isEmpty)
        XCTAssertFalse(copy.contains("\n"), "the card's copy is one line, not a paragraph")
        XCTAssertLessThan(copy.count, 90, "the copy is a line, not the paragraph the three-row list was read with")

        // What the rows carried — each persona's explanation — is what compacting
        // the card took off the screen. It stays reachable as the picker's tooltip
        // (`DemoDeviceOption.detail`), so it must not have been pasted into the
        // copy instead.
        for option in DemoDeviceOption.all {
            XCTAssertFalse(
                copy.contains(option.detail),
                "\(option.id)'s explanation belongs to the picker, not to the card's one line"
            )
        }
    }

    func testThePickerOffersEveryPersonaInTheScreensOrder() {
        let card = DemoCard()

        XCTAssertEqual(card.options, DemoDeviceOption.all, "the picker offers the personas in one order, the list's")
        XCTAssertEqual(card.options.count, 3)
        XCTAssertEqual(card.options.map(\.id), DemoDeviceOption.all.map(\.id))
    }

    func testTheCardOffersExactlyOneAction() {
        var card = DemoCard()

        XCTAssertEqual(card.actionTitle, "Enter Demo Mode")
        XCTAssertTrue(card.isEnabled)

        card.isStarting = true
        XCTAssertEqual(card.actionTitle, "Starting Demo Mode…")
        XCTAssertFalse(card.isEnabled, "an in-flight start must not be startable twice")
    }

    func testTheCardStartsOnTheTemperPersona() {
        XCTAssertEqual(
            DemoCard.default.selection, .temper,
            "a first-run visitor wants an editable keyboard, not the unlock hunt"
        )

        // The picker's selection is the id the view binds, and an id the list does
        // not have falls back to the Temper rather than to no persona at all.
        XCTAssertEqual(DemoCard(selectionID: DemoDeviceOption.stockUpstream.id).selection, .stockUpstream)
        XCTAssertEqual(DemoCard(selectionID: "no-such-persona").selection, .temper)
    }

    // MARK: - Criterion 3: the failure that belongs to the card

    func testADemoStartFailureIsExplainedInTheCard() {
        // A demo start that failed has no link to reconnect to, so the banner at
        // the top (which is about a real keyboard) is the wrong place for it.
        let card = DemoCard.forSession(
            selectionID: DemoDeviceOption.lockedTemper.id,
            isStarting: false,
            failureMessage: "The Synthetic Device did not answer.",
            hasReconnectTarget: false
        )

        XCTAssertEqual(card.failure, "The Synthetic Device did not answer.")
    }

    func testATransportFailureBelongsToTheBannerNotTheCard() {
        let card = DemoCard.forSession(
            selectionID: DemoDeviceOption.temper.id,
            isStarting: false,
            failureMessage: "The cable came out.",
            hasReconnectTarget: true
        )

        XCTAssertNil(card.failure, "a real keyboard's dropped link is the banner's to explain, once")
    }

    func testAHealthySessionLeavesTheCardQuiet() {
        let card = DemoCard.forSession(
            selectionID: DemoDeviceOption.temper.id,
            isStarting: false,
            failureMessage: nil,
            hasReconnectTarget: false
        )

        XCTAssertNil(card.failure)
        XCTAssertEqual(card.actionTitle, "Enter Demo Mode")
    }

    // MARK: - The identifiers the UI suite finds the card by

    func testTheCardAndItsPickerCarryTheIdentifiersTheUISuiteUses() {
        // `AppShellUITests` clicks these, and `UITestLaunch`'s doc comment names the
        // persona ids the picker lists. One spelling, so a rename cannot leave a
        // green UI suite asserting on elements that no longer exist.
        XCTAssertEqual(DemoCard.eyebrowIdentifier, "connect.demo.eyebrow")
        XCTAssertEqual(DemoCard.copyIdentifier, "connect.demo.copy")
        XCTAssertEqual(DemoCard.pickerIdentifier, "connect.demo.persona")
        XCTAssertEqual(DemoCard.actionIdentifier, "connect.demo.start")
        XCTAssertEqual(DemoCard.errorIdentifier, "connect.demo.error")

        let identifiers = [
            DemoCard.eyebrowIdentifier,
            DemoCard.copyIdentifier,
            DemoCard.pickerIdentifier,
            DemoCard.actionIdentifier,
            DemoCard.errorIdentifier
        ]
        XCTAssertEqual(Set(identifiers).count, identifiers.count, "two elements must not share one identifier")
    }
}
