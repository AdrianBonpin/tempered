import XCTest

/// The **Profiles** section, from the sidebar a person sees: the empty state that explains
/// itself, the one action that fills it, and a list that survives a relaunch.
///
/// ## Why this is a UI test at all
///
/// The store and its document are pinned by `ProfileStoreTests`/`ProfilesModelTests` — the
/// round trip, the atomic write, every refusal — and the spec's seam list says so: that seam
/// "misses sidebar wiring, covered by the app-shell UI tests". This is that coverage, and it
/// asserts exactly the three things a unit test cannot: the section is drawn as the sidebar's
/// **third** section, its rows show a colour, an icon and a title, and the list a person sees
/// after quitting and reopening the app is the list they had.
///
/// ## What it covers besides the list
///
/// Ticket 13's critical flow, in `testProfilesCreateApplyAndRefuseOnMismatch`: a Profile is
/// created from a session, applied in one click through the **Unsaved Changes** flow, asks
/// before replacing unsaved work, and refuses with named reasons on a keyboard that cannot
/// hold it. The refused half is real rather than staged: a Profile is saved from a Temper
/// *after a combo is added*, and a stock-ZMK persona — which does not implement combos — is
/// asked to take it.
///
/// ## What it does not cover
///
/// Renaming or deleting a profile (ticket 12) and file import/export (ticket 14). And the
/// store's file is never written into the real Application Support folder: every launch here
/// passes `--ui-test-profile-directory` (`ProfileStore.app`), which is inert without Demo Mode
/// (`ProfileStoreTests.testTheUITestDirectoryIsUsedOnlyForADemoLaunch`), so a run cannot
/// pollute the store of whoever is using the Mac.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for XCUITest on
/// macOS.
final class ProfilesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A directory per test, **named here and not created here**: the app makes it when it
    /// first saves, and nothing in a test bundle may touch the filesystem (`scripts/lint.sh`
    /// — the app-hosted test host's file reads trip the Documents-folder TCC prompt).
    private func profileDirectory() -> String {
        NSTemporaryDirectory() + "tempered-uitest-profiles-" + UUID().uuidString
    }

    /// Criterion 2's first half: the section is drawn, and with no profiles it explains
    /// itself and points at "Save current state as Profile…".
    @MainActor
    func testTheProfilesSectionExplainsItselfBeforeAnythingIsSaved() throws {
        let app = XCUIApplication.demo("temper", profileDirectory: profileDirectory())

        XCTAssertTrue(
            waitUntilExists(app.staticTexts["sidebar.profiles.empty.headline"], timeout: 30),
            "a first run is the empty state, not a failed one: \(app.staticTexts.debugDescription)"
        )
        XCTAssertTrue(app.staticTexts["sidebar.profiles.empty.detail"].exists, "the empty state explains what a Profile is")
        XCTAssertTrue(app.buttons["sidebar.profiles.save"].exists, "and points at the action that makes one")
        XCTAssertFalse(app.staticTexts["sidebar.profiles.failed.headline"].exists)
        XCTAssertEqual(
            app.staticTexts.matching(identifier: "sidebar.profile.title").count,
            0,
            "an empty store lists nothing"
        )

        // The third section in the sidebar's order — Session, Editor, Profiles. The order
        // itself is the model's (`EditorSidebarSection.allCases`, pinned in
        // `EditorShellTests`), and asserting it here by geometry would make the test depend
        // on a window big enough to show every row (the spec's own advice: prefer the
        // accessibility tree to a drawn position). What this test adds is that Profiles is
        // drawn at all, beside the other two.
        XCTAssertTrue(app.staticTexts["sidebar.section.session"].exists)
        XCTAssertTrue(app.staticTexts["sidebar.section.editor"].exists)
        XCTAssertTrue(app.staticTexts["sidebar.section.profiles"].exists)
    }

    /// Criteria 2 and 3 together: saving the current state adds a row — colour, icon, title —
    /// and quitting and relaunching the app finds the same row in the same store.
    @MainActor
    func testASavedProfileIsListedAndSurvivesARelaunch() throws {
        let directory = profileDirectory()
        let app = XCUIApplication.demo("temper", profileDirectory: directory)

        let save = app.buttons["sidebar.profiles.save"]
        XCTAssertTrue(waitUntilExists(save, timeout: 30), "the save action is offered on a live, unlocked session")
        XCTAssertTrue(save.isEnabled, "a connected, unlocked keyboard can be read for a Profile")
        save.click()

        let titles = app.staticTexts.matching(identifier: "sidebar.profile.title")
        XCTAssertTrue(
            waitUntil(timeout: 30) { titles.count == 1 },
            "saving the current state adds one row: \(app.staticTexts.debugDescription)"
        )
        // The row's spoken label is the three things it draws — title, colour, icon — and the
        // title defaults to the keyboard's own name.
        let row = titles.firstMatch
        let spoken = spokenText(row)
        XCTAssertTrue(
            spoken.contains("RanTemper"),
            "the row is titled after the keyboard it came from: \(spoken) — \(row.debugDescription)"
        )
        XCTAssertTrue(spoken.contains("Blue"), "the default colour is named: \(spoken)")
        XCTAssertTrue(spoken.contains("Keyboard"), "the default icon is named: \(spoken)")
        XCTAssertTrue(waitUntilGone(app.staticTexts["sidebar.profiles.empty.headline"], timeout: 10))

        // Quit and reopen: the list is the store's, so it is still there.
        app.terminate()
        let relaunched = XCUIApplication.demo("temper", profileDirectory: directory)

        let afterRelaunch = relaunched.staticTexts.matching(identifier: "sidebar.profile.title")
        XCTAssertTrue(
            waitUntil(timeout: 30) { afterRelaunch.count == 1 },
            "a relaunch reads the same store: \(relaunched.staticTexts.debugDescription)"
        )
        XCTAssertEqual(spokenText(afterRelaunch.firstMatch), spoken, "the same profile, envelope and all")
    }

    /// Ticket 13's critical flow, end to end and in the order the ticket writes it:
    /// **create from a session, apply, refuse on mismatch**.
    ///
    /// Three launches, because each one is a fact the app only shows from scratch:
    ///
    /// 1. A Temper session, with a combo added so the Profile holds something a stock keyboard
    ///    cannot — saved into a Profile in a directory this test names.
    /// 2. The same keyboard, fresh: the Synthetic Device starts at its stock state, so the
    ///    Profile has something to write. One click applies it, the writes land in RAM, and the
    ///    **Unsaved Changes** bar takes over — the copy says an apply is not one undoable step,
    ///    and a second click asks before replacing those unsaved changes.
    /// 3. A stock-ZMK keyboard in the same Profile list: the same click refuses the whole
    ///    Profile, names the combo it cannot hold, and leaves the keyboard alone.
    @MainActor
    func testProfilesCreateApplyAndRefuseOnMismatch() throws {
        let directory = profileDirectory()

        // 1. Create a Profile from a session — one that holds a combo, so it is a document a
        //    stock keyboard's validation has something to say about.
        let creating = XCUIApplication.demo("temper", profileDirectory: directory)
        let save = creating.buttons["sidebar.profiles.save"]
        XCTAssertTrue(waitUntilExists(save, timeout: 30), "the save action is offered on a live session")
        addACombo(in: creating)
        save.click()

        let titles = creating.staticTexts.matching(identifier: "sidebar.profile.title")
        XCTAssertTrue(
            waitUntil(timeout: 30) { titles.count == 1 },
            "the session's state is now a Profile: \(creating.staticTexts.debugDescription)"
        )
        creating.terminate()

        // 2. Apply it to the same keyboard, in a fresh session whose Synthetic Device is back at
        //    its stock state — so the Profile has a combo to write.
        let app = XCUIApplication.demo("temper", profileDirectory: directory)
        let apply = app.buttons.matching(identifier: "sidebar.profile.apply").firstMatch
        XCTAssertTrue(
            waitUntilExists(apply, timeout: 30),
            "a stored Profile offers its one-click Apply: \(app.buttons.debugDescription)"
        )
        apply.click()

        let headline = app.staticTexts["sidebar.profiles.apply.headline"]
        XCTAssertTrue(
            waitUntilExists(headline, timeout: 30),
            "an apply reports what it did: \(app.staticTexts.debugDescription)"
        )
        XCTAssertTrue(
            string(headline).contains("applied"),
            "the Profile fitted this keyboard and was applied: \(string(headline))"
        )
        // The writes are the keyboard's RAM writes, so the keyboard announced Unsaved Changes
        // and the bar above every route took over. Nothing reached NVS.
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["unsaved.indicator"], timeout: 15),
            "an applied Profile is unsaved changes, not a saved one"
        )
        XCTAssertTrue(
            reportLines(app).joined(separator: "\n").contains("not one undoable step"),
            "the report says an apply is not one undoable step: \(reportLines(app))"
        )

        // 3. A second click applies over those unsaved changes, so it asks first — and Cancel
        //    leaves the keyboard, and the report, exactly as they were.
        apply.click()
        let confirm = app.buttons["Apply and Replace"] /* ProfileApplyCopy.confirmLabel */
        XCTAssertTrue(
            waitUntilExists(confirm, timeout: 10),
            "applying over unsaved changes confirms before it writes: \(app.staticTexts.debugDescription)"
        )
        XCTAssertTrue(
            app.staticTexts.containing(
                NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", "unsaved changes to", "unsaved changes to")
            ).firstMatch.exists,
            "and the confirmation names what it would overwrite"
        )
        app.buttons["Cancel"] /* ProfileApplyCopy.cancelLabel */.click()
        XCTAssertTrue(waitUntilGone(confirm, timeout: 10), "Cancel closes the question")
        XCTAssertTrue(
            app.staticTexts["unsaved.indicator"].exists,
            "and cancelling applies nothing: the unsaved changes are still there"
        )
        app.terminate()

        // 4. The same Profile, on a keyboard that does not implement combos: refused whole,
        //    with the part that does not fit named, and the keyboard untouched.
        let stock = XCUIApplication.demo("stock-zmk", profileDirectory: directory)
        let refuseApply = stock.buttons.matching(identifier: "sidebar.profile.apply").firstMatch
        XCTAssertTrue(
            waitUntilExists(refuseApply, timeout: 30),
            "the Profile list is the store's, whichever keyboard is connected"
        )
        refuseApply.click()

        let refusal = stock.staticTexts["sidebar.profiles.apply.headline"]
        XCTAssertTrue(
            waitUntilExists(refusal, timeout: 30),
            "a Profile that does not fit reports rather than half-applying"
        )
        XCTAssertTrue(
            string(refusal).contains("Nothing was applied"),
            "the refusal says nothing was applied: \(string(refusal))"
        )
        XCTAssertTrue(
            reportLines(stock).joined(separator: "\n").contains("combo"),
            "and names the part that does not fit: \(reportLines(stock))"
        )
        XCTAssertFalse(
            stock.staticTexts["unsaved.indicator"].exists,
            "a refused Profile wrote nothing, so there is nothing unsaved"
        )
        attachScreenshot("profiles-refused", stock)
    }

    // MARK: - Driving the app

    /// Adds one combo through the Combos route — the state that makes a Profile impossible for
    /// a keyboard without the fork's combo pool. Driven the way a person drives it (the route,
    /// the empty state's offer, two keycaps, the picker's first behaviour), not by a fixture the
    /// app would never build.
    private func addACombo(in app: XCUIApplication) {
        app.staticTexts["route.combos.title"].click()
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["combos.pool.occupancy"], timeout: 30),
            "the Combos route opens on the Temper's own fork surface"
        )
        app.buttons["combos.empty.add"].click()
        app.buttons["combos.position.0"].click()
        app.buttons["combos.position.1"].click()
        let keyPress = app.buttons["combos.draft.behaviour.0"]
        XCTAssertTrue(waitUntilExists(keyPress, timeout: 10), "the picker lists the keyboard's behaviours")
        keyPress.click()
        XCTAssertTrue(
            waitUntil(timeout: 10) { app.buttons["combos.editor.save"].isEnabled },
            "a complete combo may be written"
        )
        app.buttons["combos.editor.save"].click()
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["combos.pool.occupancy"], is: "1 of 64 combo slots in use"),
            "the combo is in the pool, so the Profile saved next holds it"
        )
    }

    /// The apply report's lines, in order, as text — each line is its own element so a refusal
    /// can name several items without them running together into one string.
    private func reportLines(_ app: XCUIApplication) -> [String] {
        app.staticTexts.matching(identifier: "sidebar.profiles.apply.line").allElementsBoundByIndex
            .map { spokenText($0) }
    }

    /// A screenshot in the test report, so a red run on a hosted runner can be read without a
    /// re-run. Named, because a report with three anonymous attachments is not evidence.
    private func attachScreenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Reading elements

    /// A static text's string: SwiftUI publishes a `Text`'s string as the element's
    /// accessibility *value* on macOS, and some elements carry it in `label`.
    private func string(_ element: XCUIElement) -> String {
        spokenText(element)
    }

    /// What an element says, whichever channel macOS SwiftUI used for it.
    ///
    /// The suite's other tests read a static text's string from `value`
    /// (`UITestSupport.waitUntilValue`), while an accessibility label arrives in `label`; a
    /// row that draws three facts should be readable through whichever one carries them.
    private func spokenText(_ element: XCUIElement) -> String {
        [element.label, (element.value as? String) ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }
}
