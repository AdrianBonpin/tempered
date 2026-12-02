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
}
