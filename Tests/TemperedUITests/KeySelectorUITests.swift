import XCTest

/// The **Key Selector**, joined up: the keycode control opens the modal, the search
/// narrows it in words a keymap owner knows, and a pick writes the keycode the row
/// named — once by keyboard (Return on the first match), once with the pointer.
///
/// This is the ticket's critical flow, and it is the one in
/// `CriticalFlows.all` that `scripts/lint.sh` resolves: open, search, pick. The list
/// itself (every catalogue row offered, the headings, the aliases, the write-through
/// and its undo) is pinned at the string and device level in `KeySelectorTests`,
/// where it costs milliseconds; this file proves the *view* is wired to it.
///
/// The rows are drawn in the document's **modifier convention** (ticket 08), so the
/// pinned strings here are the default convention's — ⌘ for the GUI key — and
/// `testTheSelectorDrawsTheConventionTheDocumentCarries` proves the other one reaches
/// the same list and the same pick. The searches stay in the catalogue's own words
/// (`cmd`, `play`) under every convention, which is why they are unchanged: what a key
/// *is* is not a preference, only what it is drawn as.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for XCUITest
/// on macOS. Launches straight into Demo Mode against the Temper, so the session under
/// the modal is the same handshake every other editor test uses.
final class KeySelectorUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Opens Demo Mode, selects key 0 (`&kp Q`), and returns the app with the
    /// Behaviour Picker on screen.
    @MainActor
    private func startOnThePicker() -> XCUIApplication {
        let app = XCUIApplication.demo("temper")

        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.key.0"], timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["picker.title"], timeout: 10),
            "selecting a key opens the Behaviour Picker, which is where the keycode control lives"
        )
        return app
    }

    @MainActor
    func testTheKeycodeControlOpensTheSelectorSearchNarrowsItAndAPickLands() throws {
        let app = startOnThePicker()

        // Criterion 1: the editor's keycode parameter opens the modal. The control is a
        // **button**, not a pop-up: the flat ungrouped menu is gone, so there is exactly
        // one way to pick a keycode.
        let control = app.buttons["picker.parameter.0"]
        XCTAssertTrue(waitUntilExists(control, timeout: 10), "`&kp`'s key parameter has a control")
        XCTAssertEqual(control.value as? String, "Q", "and it shows the keycode the key holds")
        control.click()

        XCTAssertTrue(
            waitUntilExists(app.staticTexts["keyselector.title"], timeout: 10),
            "the control opens the Key Selector"
        )
        XCTAssertTrue(app.staticTexts["keyselector.current"].exists,
            "the modal names the keycode the parameter currently holds"
        )
        XCTAssertEqual(
            app.staticTexts["keyselector.mode"].value as? String,
            "List",
            "the modal says which view mode it is showing — the data ticket 10's toggle writes"
        )

        // Criterion 2: the catalogue's groups are the list's headings, and its rows are
        // the options. The first heading is what a fresh list shows — the rest are
        // reached by the search below, because a heading scrolled off screen is not in
        // the accessibility tree.
        XCTAssertTrue(app.staticTexts["keyselector.group.Letters"].exists)
        XCTAssertTrue(app.buttons["keyselector.option.0x04"].exists, "`A` is offered under Letters")

        // Criterion 3: `cmd` is the word a Mac keymap owner knows, and it finds LGUI —
        // while a keycode that is not a match leaves the list. The row is announced in
        // both of its spellings, which is what VoiceOver reads.
        let search = app.textFields["keyselector.search"]
        search.click()
        search.typeText("cmd")

        XCTAssertTrue(waitUntilExists(app.buttons["keyselector.option.0xE3"], timeout: 10))
        XCTAssertTrue(app.staticTexts["keyselector.group.Modifiers"].exists, "`cmd`'s matches are filed under Modifiers")
        XCTAssertTrue(
            waitUntilGone(app.buttons["keyselector.option.0x04"], timeout: 10),
            "the search filters the list rather than scrolling it"
        )
        XCTAssertTrue(waitUntilGone(app.staticTexts["keyselector.group.Letters"], timeout: 10), "and drops an empty heading")
        XCTAssertEqual(
            app.buttons["keyselector.option.0xE3"].label,
            "⌘",
            "a row is drawn and announced in the document's convention — macOS glyphs by default"
        )

        // Criterion 4 and 6: Return in the search field picks the first match — the
        // keyboard path the footer documents — and the pick is the parameter write the
        // flat menu made, so the keycap relabels from what the keyboard now holds.
        app.typeKey(.return, modifierFlags: [])

        XCTAssertTrue(
            waitUntilGone(app.staticTexts["keyselector.title"], timeout: 10),
            "a pick closes the modal and leaves the picker on the key"
        )
        XCTAssertTrue(
            waitUntilValue(app.buttons["keymap.key.0"], is: "⌘, KP, Key Press"),
            "the keycap reads the keycode that was picked, in the convention the row was drawn in"
        )
        XCTAssertEqual(app.buttons["picker.parameter.0"].value as? String, "⌘", "and so does the control")
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["keymap.selection"], beginsWith: "Key 0, ⌘", timeout: 10),
            "the selection is still key 0: a keycode pick tunes the key, it does not advance like a behaviour assign"
        )

        // A keycode pick is an undoable write like any other parameter edit: ⌘Z puts `Q`
        // back. Clicking the keycap first takes focus out of the search field, so ⌘Z is
        // the editor's undo rather than the text field's.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(waitUntilValue(app.staticTexts["picker.current"], is: "⌘"))
        app.typeKey("z", modifierFlags: .command)
        XCTAssertTrue(waitUntilValue(app.buttons["keymap.key.0"], is: "Q, KP, Key Press"))

        // The pointer path, and a keycode the search reaches by the word on the key:
        // `play` finds ZMK's Play/Pause, and one click on the row writes it.
        control.click()
        XCTAssertTrue(waitUntilExists(app.staticTexts["keyselector.title"], timeout: 10))
        let reopenedSearch = app.textFields["keyselector.search"]
        reopenedSearch.click()
        reopenedSearch.typeText("play")

        let playPause = app.buttons["keyselector.option.0xE8"]
        XCTAssertTrue(waitUntilExists(playPause, timeout: 10), "`play` finds the Play/Pause keycode")
        playPause.click()

        XCTAssertTrue(
            waitUntilValue(app.buttons["keymap.key.0"], is: "Play/Pause, KP, Key Press"),
            "and the keycap says what the keyboard holds — not a hex usage, and not a different key"
        )
        XCTAssertTrue(
            waitUntilGone(app.staticTexts["keyselector.title"], timeout: 10),
            "the modal is closed, with the pick written"
        )
    }

    /// The convention reaches the selector, and the search does not follow it.
    ///
    /// Ticket 08 makes one preference decide how every surface spells a modifier; the
    /// Key Selector is a surface, so a list drawing `LGUI` under Text where the keycap
    /// behind it drew ⌘ — or the other way round — is the disagreement the setting exists
    /// to prevent. Switching the pane to Text therefore repaints the rows, while `cmd`
    /// still finds the GUI key by the word a keymap uses rather than by the glyph it now
    /// draws.
    @MainActor
    func testTheSelectorDrawsTheConventionTheDocumentCarries() throws {
        let app = startOnThePicker()
        let control = app.buttons["picker.parameter.0"]
        XCTAssertTrue(waitUntilExists(control, timeout: 10))

        /// Opens the selector and narrows it to the GUI keys — the first heading is what a
        /// fresh list shows, and the modifiers are reached by the search.
        func openSelectorAndFindTheGUIKey() -> XCUIElement {
            control.click()
            XCTAssertTrue(waitUntilExists(app.staticTexts["keyselector.title"], timeout: 10))
            let search = app.textFields["keyselector.search"]
            search.click()
            search.typeText("cmd")
            let row = app.buttons["keyselector.option.0xE3"]
            XCTAssertTrue(waitUntilExists(row, timeout: 10), "`cmd` finds LGUI under this convention too")
            return row
        }

        // The default: macOS glyphs, on a launch with no settings action at all.
        XCTAssertEqual(openSelectorAndFindTheGUIKey().label, "⌘")
        app.buttons["keyselector.close"].click()
        XCTAssertTrue(waitUntilGone(app.staticTexts["keyselector.title"], timeout: 10))

        // Ticket 08's pane, like a person opens it, and one click on Text.
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(
            waitUntilExists(app.radioButtons["Text"], timeout: 10),
            "⌘, opened the Settings scene"
        )
        app.radioButtons["Text"].click()

        // Back to the editor. ⌘W closes the Settings window, which is a window of its own.
        app.typeKey("w", modifierFlags: .command)
        XCTAssertTrue(waitUntilGone(app.radioButtons["Text"], timeout: 10), "⌘W closed the Settings window")

        // And the same list draws the catalogue's own spelling, so the row and the keycap
        // beside it agree again. The search is still `cmd`: the words to type did not move.
        XCTAssertEqual(openSelectorAndFindTheGUIKey().label, "LGUI, Left GUI", "Text draws v1's spellings")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(
            waitUntilValue(app.buttons["keymap.key.0"], is: "LGUI, KP, Key Press"),
            "and the pick lands in the same convention the row was drawn in"
        )
        XCTAssertEqual(app.buttons["picker.parameter.0"].value as? String, "LGUI", "as does the control")
    }
}
