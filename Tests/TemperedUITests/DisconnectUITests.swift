import XCTest

/// Ticket 06 in Demo Mode: the way out of the editor, and the confirm it raises when
/// the keyboard is holding RAM-only edits.
///
/// Two methods, one surface. The first is the **control**: the toolbar button and the
/// app-menu item exist during a session, are named with the session's own verb, and are
/// not offered when there is nothing connected — which also proves the menu follows the
/// session rather than being built once at launch. The second is the flow the ticket
/// calls its definition of done, and it is entered in `CriticalFlows` so the lint gate
/// resolves it.
///
/// Demo Mode is the only session a UI test can drive (AGENTS.md: never a real keyboard),
/// so the verb here is **Leave** — the session's own word for ending a synthetic
/// session (`EditorSession.endingVerb`). The keyboard's spelling, *Disconnect*, and the
/// three answers' semantics are pinned against a real session at the unit level
/// (`DisconnectTests`), because that is where a keyboard can be faked honestly.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for XCUITest on
/// macOS.
final class DisconnectUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A static text's string on macOS: SwiftUI publishes a `Text`'s string as the
    /// element's accessibility *value*, not its label (a `Button` publishes its label).
    private func string(_ element: XCUIElement) -> String {
        (element.value as? String) ?? element.label
    }

    // MARK: - Criterion 1: reachable in the toolbar and the app menu

    @MainActor
    func testTheToolbarAndTheAppMenuOfferTheExitOnlyDuringASession() throws {
        // No launch argument: this test starts on the connect screen, because the
        // question includes what the menu says when nothing is connected.
        let app = XCUIApplication()
        app.launch()

        let startDemo = app.buttons["connect.demo.start"]
        XCTAssertTrue(waitUntilExists(startDemo, timeout: 30), "the connect screen is the first screen")
        app.activate()

        // Nothing connected: no toolbar control, and the app menu's item is there but
        // disabled — a menu that decides once at launch would stay disabled from here.
        XCTAssertFalse(
            app.buttons["shell.disconnect"].exists,
            "the connect screen has no session to end, so it offers no exit"
        )
        let appMenu = app.menuBars.menuBarItems["Tempered"]
        XCTAssertTrue(waitUntilExists(appMenu, timeout: 20), "the app menu is named after the app")
        appMenu.click()
        let disconnectedItem = app.menuItems["Disconnect"]
        XCTAssertTrue(
            waitUntilExists(disconnectedItem, timeout: 5),
            "the app menu carries the exit even when there is nothing to end"
        )
        XCTAssertFalse(disconnectedItem.isEnabled, "and it is disabled until a session is live")
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])

        // A live session: the toolbar control and the menu item, both named with the
        // session's verb — Demo Mode is left, not disconnected.
        startDemo.click()
        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.key.0"], timeout: 30),
            "Demo Mode opens the shell"
        )

        let toolbarExit = app.buttons["shell.disconnect"]
        XCTAssertTrue(
            waitUntilExists(toolbarExit, timeout: 15),
            "the toolbar offers the way out of a live session"
        )
        XCTAssertEqual(
            toolbarExit.label, "Leave Demo Mode",
            "the control is named with the session's verb, not a second spelling"
        )

        appMenu.click()
        let liveItem = app.menuItems["Leave Demo Mode"]
        XCTAssertTrue(
            waitUntilExists(liveItem, timeout: 5),
            "the app menu offers the same exit, in the same words"
        )
        XCTAssertTrue(liveItem.isEnabled, "and a live session can be ended from it")
        app.typeKey(XCUIKeyboardKey.escape, modifierFlags: [])
    }

    // MARK: - Criterion 4: the critical flow — disconnect with unsaved changes

    /// The ticket's critical flow: an edit, the way out, the confirm, Cancel keeping the
    /// session, and then Discard and Leave returning to the connect screen.
    ///
    /// The assertions are on the accessibility tree — the bar, the confirm's own
    /// buttons, the connect screen — so what is proven is that the click reaches the
    /// session's pending-ending machinery and that its answer is what the screen shows,
    /// not that a local flag moved.
    @MainActor
    func testDisconnectingWithUnsavedChangesAsksThenLeavesTheEditor() throws {
        let app = XCUIApplication.demo("temper")

        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.key.0"], timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )

        // One edit, the way a person makes one — the same edit `UnsavedChangesUITests`
        // makes, because the question here is the way out, not the edit.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["picker.title"], timeout: 10),
            "selecting a key opens the Behaviour Picker"
        )
        let search = app.textFields["picker.search"]
        search.click()
        search.typeText("momentary")
        XCTAssertTrue(
            waitUntilExists(app.buttons["picker.behaviour.3"], timeout: 10),
            "the search narrows the list to the behaviour this test binds"
        )
        app.buttons["picker.behaviour.3"].click()

        XCTAssertTrue(
            waitUntilExists(app.staticTexts["unsaved.indicator"], timeout: 15),
            "the keyboard's unsaved-changes announcement should raise the bar"
        )

        // The way out, from the toolbar. With RAM-only edits it must ask first.
        let exit = app.buttons["shell.disconnect"]
        XCTAssertTrue(waitUntilExists(exit, timeout: 10), "a live session offers the exit")
        exit.click()

        XCTAssertTrue(
            waitUntilExists(app.staticTexts["Leave with unsaved changes?"], timeout: 10),
            "disconnecting with unsaved changes asks before it loses anything"
        )
        // The three answers, in the session's verb: Save first, discard deliberately, or
        // stay. The keyboard's spelling of the same three is pinned in `DisconnectTests`.
        let saveAndLeave = app.buttons["Save and Leave"]
        XCTAssertTrue(waitUntilExists(saveAndLeave, timeout: 5), "Save and… is offered")
        XCTAssertTrue(app.buttons["Discard and Leave"].exists, "Discard and… is offered")
        XCTAssertTrue(app.buttons["Cancel"].exists, "and so is Cancel")

        // Cancel: the session stays, edits and all.
        app.buttons["Cancel"].click()
        XCTAssertTrue(
            waitUntilGone(app.staticTexts["Leave with unsaved changes?"], timeout: 10),
            "Cancel takes the question away"
        )
        XCTAssertTrue(
            app.staticTexts["unsaved.indicator"].exists,
            "and keeps the session exactly as it was, bar and all"
        )
        XCTAssertFalse(app.buttons["connect.demo.start"].exists, "the editor is still the screen")

        // Discard and Leave: the edits are dropped deliberately, and the app returns to
        // the connect screen — the session, not just the question, is over.
        exit.click()
        let discardAndLeave = app.buttons["Discard and Leave"]
        XCTAssertTrue(waitUntilExists(discardAndLeave, timeout: 10), "the confirm returns")
        discardAndLeave.click()

        XCTAssertTrue(
            waitUntilExists(app.buttons["connect.demo.start"], timeout: 15),
            "confirming returns to the connect screen"
        )
        XCTAssertFalse(app.staticTexts["demo.banner"].exists, "the banner belonged to the session")
        XCTAssertFalse(app.staticTexts["unsaved.indicator"].exists, "and so did the bar")
        XCTAssertFalse(app.buttons["shell.disconnect"].exists, "there is nothing left to disconnect")
    }
}
