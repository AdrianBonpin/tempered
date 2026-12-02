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
/// ## What it does not cover
///
/// Applying a profile (ticket 13), renaming or deleting one (ticket 12), and file
/// import/export (ticket 14) — none of those verbs exist in this build. And the store's file
/// is never written into the real Application Support folder: every launch here passes
/// `--ui-test-profile-directory` (`ProfileStore.app`), which is inert without Demo Mode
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

        let manage = app.buttons["Manage \(original)"]
        XCTAssertTrue(waitUntilExists(manage, timeout: 30), "a row offers the manage popover: \(app.buttons.debugDescription)")
        manage.click()

        XCTAssertTrue(
            waitUntilExists(app.textFields["profile.manage.title"], timeout: 15),
            "the popover offers a name field: \(app.debugDescription)"
        )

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
        app.buttons["Manage \(original)"].click()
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
        app.buttons["Manage \(copyName)"].click()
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
