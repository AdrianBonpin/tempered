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
/// Ticket 12's inline management, in the row's own popover: the curated icon and colour sets
/// and nothing else, a rename done from the keyboard, a duplicate that leaves the original
/// alone, and a delete that asks first, names the one Profile it drops, and removes exactly
/// that one.
///
/// Ticket 14's file verbs, as far as a UI test can go: **Import…** offered on the section (it is
/// a question about a file, so no keyboard gates it), **Export…** on the row it writes out, and
/// the sentence that says full validation against a keyboard happens when the Profile is
/// applied. Neither panel is clicked — an `NSSavePanel`/`NSOpenPanel` is drawn out of process,
/// so a click on it is not a click this process can make; the file-layer outcomes are
/// `ProfilesFileImportTests`'.
///
/// ## What it does not cover
///
/// What happens inside a save or open panel, which is why the file layer is
/// `ProfileFileIO`'s seam and not the app's. And the
/// store's file is never written into the real Application Support folder: every launch here
/// passes `--ui-test-profile-directory` (`ProfileStore.app`), which is inert without Demo Mode
/// (`ProfileStoreTests.testTheUITestDirectoryIsUsedOnlyForADemoLaunch`), so a run cannot
/// pollute the store of whoever is using the Mac.
///
/// ## The row's verbs are revealed, not always drawn
///
/// A Profile row is quiet at rest — its colour dot, its icon and its title — and shows Apply,
/// Manage and Export while the pointer is over it, while it is the row in use, or while it has
/// keyboard focus (`ProfileRowReveal`). So every test here that presses a row's verb first puts
/// the pointer over the row (`revealVerbs`), which is what a person does too. What a hosted unit
/// test cannot say is that hovering actually draws them, so
/// `testARowsVerbsAreQuietAtRestAndArriveWhenTheRowIsInPlay` says it here.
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

        // The section's prose is behind the ⓘ in its heading rather than under the first row, so
        // the list is a list. It is one click away and never hover-only: this is the click a
        // person makes, and what it opens is what used to be drawn here.
        XCTAssertFalse(
            app.staticTexts["sidebar.profiles.empty.detail"].exists,
            "the explaining paragraph is not in the list: the section shows its rows"
        )
        let info = app.buttons["sidebar.section.profiles.info"]
        XCTAssertTrue(waitUntilExists(info, timeout: 10), "the Profiles heading carries its ⓘ: \(app.buttons.debugDescription)")
        info.click()
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["sidebar.profiles.empty.detail"], timeout: 10),
            "the ⓘ opens the section's prose: \(app.staticTexts.debugDescription)"
        )
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitUntilGone(app.staticTexts["sidebar.profiles.empty.detail"], timeout: 10), "Escape closes the ⓘ")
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
        revealVerbs(forRowContaining: Self.deviceName, in: app)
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
        revealVerbs(forRowContaining: Self.deviceName, in: stock)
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

    // MARK: - The file verbs, on screen (ticket 14)

    /// Ticket 14's surface, as a person sees it: **Import…** offered with nothing but a session
    /// at all, **Export…** on the row it writes out, and the sentence that says where the real
    /// validation happens.
    ///
    /// Neither panel is clicked, and that is not a shortcut: an `NSSavePanel`/`NSOpenPanel` is
    /// drawn by an out-of-process service since macOS 10.15, so a click on it is not a click this
    /// process can make, and one opened anyway would hold the machine-wide test lock until a
    /// person dismissed it. The file-layer outcomes — a file imported, a refusal whole, the
    /// round trip — are pinned in `ProfilesFileImportTests`; what only this test can say is that
    /// the verbs and the honest sentence are on screen.
    @MainActor
    func testTheFileVerbsAndTheApplyTimeNoteAreOnScreen() throws {
        let app = XCUIApplication.demo("temper", profileDirectory: profileDirectory())

        let importButton = app.buttons["sidebar.profiles.import"]
        XCTAssertTrue(
            waitUntilExists(importButton, timeout: 30),
            "Import is offered on the Profiles section: \(app.buttons.debugDescription)"
        )
        XCTAssertTrue(importButton.isEnabled, "importing a settings file is not gated on the keyboard")

        // The copy that qualifies the import is the section's, one click deep in the heading's ⓘ
        // (a paragraph in the list was eating the rows' room). Opening the ⓘ is a click a person
        // makes; it is not a tooltip, and VoiceOver reads the same paragraph there.
        let info = app.buttons["sidebar.section.profiles.info"]
        XCTAssertTrue(waitUntilExists(info, timeout: 10))
        info.click()
        let note = app.staticTexts["sidebar.profiles.import.note"]
        XCTAssertTrue(
            waitUntilExists(note, timeout: 10),
            "the copy that qualifies the import is reachable with the action it qualifies: \(app.staticTexts.debugDescription)"
        )
        let noteText = [note.label, (note.value as? String) ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        XCTAssertTrue(noteText.contains("Full validation against a keyboard"), noteText)
        XCTAssertTrue(noteText.contains("apply the Profile"), noteText)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitUntilGone(note, timeout: 10), "the popover closes and the list is a list again")

        // A row offers its own Export — the stored Profile is the thing that is written out.
        let save = app.buttons["sidebar.profiles.save"]
        XCTAssertTrue(waitUntilExists(save, timeout: 30))
        save.click()

        let titles = app.staticTexts.matching(identifier: "sidebar.profile.title")
        XCTAssertTrue(waitUntil(timeout: 30) { titles.count == 1 }, "a saved profile is listed: \(app.staticTexts.debugDescription)")
        revealVerbs(forRowContaining: Self.deviceName, in: app)
        let export = app.buttons["sidebar.profile.export"]
        XCTAssertTrue(
            waitUntilExists(export, timeout: 15),
            "the row carries the Export verb: \(app.buttons.debugDescription)"
        )
        XCTAssertTrue(export.isEnabled)
    }

    /// The row's quiet-at-rest rule, on screen: a row nothing is touching draws no verbs at all,
    /// the pointer arriving draws all three, and the pointer leaving takes them away again.
    ///
    /// This is the half of the no-wrap fix a hosted unit test cannot say. `ProfileRowLayoutTests`
    /// proves the verbs cannot wrap at any width; this proves they are not drawn at rest, which is
    /// the state the owner asked for — and that they do arrive, which is what keeps a quiet row
    /// from being a row with no verbs at all.
    @MainActor
    func testARowsVerbsAreQuietAtRestAndArriveWhenTheRowIsInPlay() throws {
        let app = XCUIApplication.demo("temper", profileDirectory: profileDirectory())
        saveAProfile(in: app)

        let titles = app.staticTexts.matching(identifier: "sidebar.profile.title")
        let apply = app.buttons["sidebar.profile.apply"]
        let manage = app.buttons.matching(identifier: "sidebar.profile.manage").firstMatch
        let export = app.buttons["sidebar.profile.export"]

        // At rest: the row is a colour dot, an icon and a title. The pointer is put somewhere
        // else first — saving a Profile moved the row under wherever the save click left it.
        XCTAssertTrue(waitUntilExists(titles.firstMatch, timeout: 30))
        app.staticTexts["sidebar.section.session"].hover()
        XCTAssertTrue(
            waitUntil(timeout: 15) { !apply.exists },
            "an untouched row drew its Apply verb: \(app.buttons.debugDescription)"
        )
        XCTAssertFalse(manage.exists, "an untouched row drew its Manage verb: \(app.buttons.debugDescription)")
        XCTAssertFalse(export.exists, "an untouched row drew its Export verb: \(app.buttons.debugDescription)")
        attachScreenshot("profiles-row-at-rest", app)

        // The pointer over the row draws all three.
        revealVerbs(forRowContaining: Self.deviceName, in: app)
        XCTAssertTrue(
            waitUntilExists(apply, timeout: 15),
            "hovering a row draws its verbs: \(app.buttons.debugDescription)"
        )
        XCTAssertTrue(manage.exists, "hovering a row draws all of its verbs")
        XCTAssertTrue(export.exists, "hovering a row draws all of its verbs")
        // One line, measured on the control the app really drew: `ProfileRowLayoutTests` sweeps
        // the row's widths in a host, and this is the same claim about the sidebar on screen.
        XCTAssertLessThanOrEqual(
            apply.frame.height,
            22,
            "the Apply verb is drawn \(apply.frame.height) points tall in the sidebar, which is more than one line of a 14-point title"
        )
        XCTAssertGreaterThan(apply.frame.width, 0, "the Apply verb is drawn with no width at all")
        attachScreenshot("profiles-row-revealed", app)

        // And the pointer leaving takes them away again: quiet, not merely faint.
        app.staticTexts["sidebar.section.session"].hover()
        XCTAssertTrue(
            waitUntilGone(apply, timeout: 15),
            "the verbs stayed after the pointer left the row: \(app.buttons.debugDescription)"
        )
    }

    // MARK: - Revealing a row's verbs

    /// Puts the pointer over the row speaking `title`, which is how its three verbs are drawn: a
    /// row at rest shows only its colour dot, its icon and its title (`ProfileRowReveal`).
    ///
    /// The row is found through the accessibility tree rather than by a drawn position, so the
    /// finder does not care how wide the sidebar is or where the row landed — the same rule the
    /// rest of this suite follows.
    @MainActor
    private func revealVerbs(forRowContaining title: String, in app: XCUIApplication) {
        let titles = app.staticTexts.matching(identifier: "sidebar.profile.title")
        XCTAssertTrue(
            waitUntilExists(titles.firstMatch, timeout: 30),
            "a stored Profile is listed before its verbs can be revealed: \(app.staticTexts.debugDescription)"
        )
        for index in 0..<titles.count where spokenText(titles.element(boundBy: index)).contains(title) {
            titles.element(boundBy: index).hover()
            return
        }
        XCTFail("no Profile row speaks \"\(title)\": \(app.staticTexts.debugDescription)")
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

    // MARK: - Inline management (ticket 12)

    /// Criteria 1, 2 and 6, from the row a person clicks: the manage popover offers rename
    /// (a field), icon, colour, duplicate and delete; the choices are the curated sets and
    /// nothing else; and the rename is done from the keyboard — typed, Return, Escape — with
    /// no pointer involved after the popover is open.
    @MainActor
    func testTheManagePopoverOffersTheCuratedChoicesAndRenamesFromTheKeyboard() throws {
        let directory = profileDirectory()
        let app = XCUIApplication.demo("temper", profileDirectory: directory)
        saveAProfile(in: app)
        let original = Self.deviceName

        revealVerbs(forRowContaining: original, in: app)
        let manage = app.buttons["Manage \(original)"]
        XCTAssertTrue(waitUntilExists(manage, timeout: 30), "a row offers the manage popover: \(app.buttons.debugDescription)")
        manage.click()

        XCTAssertTrue(
            waitUntilExists(app.textFields["profile.manage.title"], timeout: 15),
            "the popover offers a name field: \(app.debugDescription)"
        )
        attachScreenshot("profile-manage-popover", app)

        // The curated sets, and only them: eight icons from `ProfileIcon.allCases`, ten
        // colour swatches from `ProfileColor.allCases` — both pinned as data by
        // `ProfileStyleTests`, and both drawn here as buttons rather than as a free-form
        // picker, which is what the spec's open question 4 asks for.
        let icons = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "profile.manage.icon.")
        )
        let colors = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "profile.manage.color.")
        )
        XCTAssertEqual(icons.count, 8, "the popover offers the curated icon set: \(icons.debugDescription)")
        XCTAssertEqual(colors.count, 10, "the popover offers the palette's presets: \(colors.debugDescription)")
        XCTAssertTrue(app.buttons["profile.manage.icon.flame"].exists, "a curated glyph the row can wear")
        XCTAssertTrue(app.buttons["profile.manage.color.amber"].exists, "a palette swatch the row can wear")
        XCTAssertTrue(app.buttons["profile.manage.duplicate"].exists, "duplicating is offered inline")
        XCTAssertTrue(app.buttons["profile.manage.delete"].exists, "deleting is offered inline, and asks first")

        // Rename from the keyboard: select all, type, Return.
        let field = app.textFields["profile.manage.title"]
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Travel board")
        field.typeKey(.return, modifierFlags: [])

        let titles = app.staticTexts.matching(identifier: "sidebar.profile.title")
        XCTAssertTrue(
            waitUntil(timeout: 15) { spokenText(titles.firstMatch).contains("Travel board") },
            "the renamed row carries the typed title: \(titles.firstMatch.debugDescription)"
        )

        // The choices are made with a click each, and the row says what it now wears.
        app.buttons["profile.manage.icon.flame"].click()
        app.buttons["profile.manage.color.amber"].click()
        XCTAssertTrue(
            waitUntil(timeout: 15) {
                let spoken = spokenText(titles.firstMatch)
                return spoken.contains("Amber") && spoken.contains("Flame")
            },
            "the row names the icon and colour it now wears: \(titles.firstMatch.debugDescription)"
        )

        // Escape puts the popover away without a pointer, and the change it committed stays.
        field.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitUntilGone(field, timeout: 15), "Escape closes the popover")
        XCTAssertTrue(spokenText(titles.firstMatch).contains("Travel board"))

        // And the store, not the screen, is where it landed: a relaunch shows the same row.
        app.terminate()
        let relaunched = XCUIApplication.demo("temper", profileDirectory: directory)
        XCTAssertTrue(
            waitUntil(timeout: 30) {
                spokenText(relaunched.staticTexts.matching(identifier: "sidebar.profile.title").firstMatch)
                    .contains("Travel board")
            },
            "a rename survives a relaunch: \(relaunched.staticTexts.debugDescription)"
        )
    }

    /// Criteria 3 and 4: duplicating makes an independent copy titled "Copy", editing the copy
    /// leaves the original alone, and deleting asks first — naming the one profile it drops —
    /// and then removes exactly that one.
    @MainActor
    func testDuplicatingKeepsTheOriginalAndDeletingRemovesOnlyTheCopy() throws {
        let directory = profileDirectory()
        let app = XCUIApplication.demo("temper", profileDirectory: directory)
        let original = Self.deviceName
        saveAProfile(in: app)

        // Duplicate the original.
        revealVerbs(forRowContaining: original, in: app)
        let originalManage = app.buttons["Manage \(original)"]
        XCTAssertTrue(waitUntilExists(originalManage, timeout: 15), "the row's verbs arrive with the pointer")
        originalManage.click()
        let duplicate = app.buttons["profile.manage.duplicate"]
        XCTAssertTrue(waitUntilExists(duplicate, timeout: 15), "duplicating is offered inline")
        duplicate.click()

        let titles = app.staticTexts.matching(identifier: "sidebar.profile.title")
        XCTAssertTrue(waitUntil(timeout: 15) { titles.count == 2 }, "a copy joins the list: \(app.staticTexts.debugDescription)")
        let copyName = "\(original) Copy"
        XCTAssertTrue(
            waitUntil(timeout: 15) { spokenText(titles.element(boundBy: 1)).contains(copyName) },
            "the copy says it is one: \(titles.element(boundBy: 1).debugDescription)"
        )

        app.buttons["profile.manage.done"].click()

        // Edit the copy: the original must not move.
        revealVerbs(forRowContaining: copyName, in: app)
        let copyManage = app.buttons["Manage \(copyName)"]
        XCTAssertTrue(waitUntilExists(copyManage, timeout: 15), "the copy has verbs of its own")
        copyManage.click()
        let field = app.textFields["profile.manage.title"]
        XCTAssertTrue(waitUntilExists(field, timeout: 15), "the copy is managed on its own")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Copy, edited")
        field.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(
            waitUntil(timeout: 15) { spokenText(titles.firstMatch).contains(original) },
            "editing the copy never touches the original: \(titles.firstMatch.debugDescription)"
        )
        XCTAssertTrue(
            waitUntil(timeout: 15) { spokenText(titles.element(boundBy: 1)).contains("Copy, edited") },
            "the copy carries its own title: \(titles.element(boundBy: 1).debugDescription)"
        )

        // Delete the copy: the confirmation names it and promises the keyboard is untouched.
        //
        // macOS presents SwiftUI's alert as a sheet in the same accessibility tree (the layer
        // removal confirm is read the same way in `LayerManagementUITests`), so the confirm is
        // found by its identifier among the app's buttons rather than through `app.alerts`.
        app.buttons["profile.manage.delete"].click()
        let confirm = app.buttons["profile.manage.delete.confirm"]
        XCTAssertTrue(waitUntilExists(confirm, timeout: 15), "deleting asks first: \(app.debugDescription)")

        let confirmation = app.sheets.firstMatch.staticTexts.allElementsBoundByIndex.map(spokenText).joined(separator: " | ")
        XCTAssertTrue(
            confirmation.contains("Copy, edited"),
            "the confirmation names the Profile it drops: \(confirmation)"
        )
        XCTAssertTrue(
            confirmation.contains("Nothing on the keyboard changes"),
            "and says the keyboard is untouched: \(confirmation)"
        )
        confirm.click()

        XCTAssertTrue(
            waitUntil(timeout: 15) { titles.count == 1 },
            "only the copy is removed: \(app.staticTexts.debugDescription)"
        )
        XCTAssertTrue(
            spokenText(titles.firstMatch).contains(original),
            "the profile that was not deleted is still there: \(titles.firstMatch.debugDescription)"
        )

        // The delete is the store's: it is still gone after a relaunch.
        app.terminate()
        let relaunched = XCUIApplication.demo("temper", profileDirectory: directory)
        let afterRelaunch = relaunched.staticTexts.matching(identifier: "sidebar.profile.title")
        XCTAssertTrue(waitUntil(timeout: 30) { afterRelaunch.count == 1 }, "one profile is left in the store")
        XCTAssertTrue(spokenText(afterRelaunch.firstMatch).contains(original))
    }

    /// Saves the current state and waits for its row.
    @MainActor
    private func saveAProfile(in app: XCUIApplication) {
        let save = app.buttons["sidebar.profiles.save"]
        XCTAssertTrue(waitUntilExists(save, timeout: 30), "the save action is offered on a live, unlocked session")
        save.click()
        XCTAssertTrue(
            waitUntil(timeout: 30) { app.staticTexts.matching(identifier: "sidebar.profile.title").count == 1 },
            "saving the current state adds one row: \(app.staticTexts.debugDescription)"
        )
    }

    /// The keyboard the Demo Mode personas report, and therefore the default title of a
    /// profile saved from one (`ProfilesModelTests` pins the defaulting rule).
    private static let deviceName = "RanTemper"
}
