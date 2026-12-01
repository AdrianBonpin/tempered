import XCTest

/// Quick-assign on Demo Mode: select a key, pick a behaviour in the bottom
/// Behaviour Picker, watch the keycap relabel, watch the selection advance, and
/// ⌘Z write the previous binding back.
///
/// Assertions are on the accessibility tree — the keycaps' published labels, the
/// picker's group headings and behaviour buttons, the footer's selection line —
/// because that is what proves the *view* reflects what the Synthetic Temper
/// holds. The protocol half (that the write really reached the keyboard) is pinned
/// in `QuickAssignTests`, against the device itself.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for
/// XCUITest on macOS.
final class QuickAssignUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func startDemoWithCanvas() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()

        let startDemo = app.buttons["connect.demo.start"]
        XCTAssertTrue(startDemo.waitForExistence(timeout: 30), "the connect screen should offer Demo Mode")
        startDemo.click()

        XCTAssertTrue(app.staticTexts["demo.banner"].waitForExistence(timeout: 30))
        XCTAssertTrue(
            app.buttons["keymap.key.0"].waitForExistence(timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )
        return app
    }

    /// Waits for a static text's accessibility **value** to become `expected`.
    ///
    /// SwiftUI publishes a `Text`'s string as the element's value, not its label
    /// (a `Button` publishes its label), so reading the wrong one is how a test
    /// passes while asserting nothing.
    private func waitForValue(_ element: XCUIElement, _ expected: String, timeout: TimeInterval = 15) {
        let matched = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", expected),
            object: element
        )
        wait(for: [matched], timeout: timeout)
    }

    private func waitForLabel(_ element: XCUIElement, _ expected: String, timeout: TimeInterval = 15) {
        let matched = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", expected),
            object: element
        )
        wait(for: [matched], timeout: timeout)
    }

    // MARK: - Criteria 1, 3, 4 and 5 in one pass

    @MainActor
    func testQuickAssignRelabelsAdvancesAndUndoRestores() throws {
        let app = startDemoWithCanvas()

        // Key 0 starts as `&kp Q` on the base layer.
        XCTAssertEqual(app.buttons["keymap.key.0"].label, "Key 0, Q, KP, Key Press")
        XCTAssertFalse(app.buttons["picker.behaviour.3"].exists, "the picker is closed until a key is selected")

        // Criterion 1: selecting a key opens the picker, grouped and searchable.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(
            app.staticTexts["picker.title"].waitForExistence(timeout: 10),
            "selecting a key opens the Behaviour Picker in the bottom panel"
        )
        XCTAssertTrue(app.staticTexts["picker.group.Key"].exists, "behaviours that ask for a key are grouped together")
        XCTAssertTrue(app.staticTexts["picker.group.Layer"].exists)
        XCTAssertTrue(app.buttons["picker.behaviour.0"].exists, "`Key Press` is listed by the device's display name")

        let search = app.textFields["picker.search"]
        search.click()
        search.typeText("momentary")

        XCTAssertTrue(app.buttons["picker.behaviour.3"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["picker.behaviour.0"].exists, "the search filters the list")

        // Criterion 3 and 4: one click writes, the keycap relabels, the selection
        // advances to the next key in row order.
        app.buttons["picker.behaviour.3"].click()

        waitForLabel(app.buttons["keymap.key.0"], "Key 0, KEY, ML, Momentary Layer")
        waitForValue(app.staticTexts["keymap.selection"], "Key 1, W, KP, Key Press")
        XCTAssertFalse(app.staticTexts["keymap.write.inflight"].exists, "the write has landed")

        // Criterion 1 and 2 again for the key the picker has moved to: the
        // parameter area is generated for whatever the selected key carries.
        XCTAssertTrue(
            app.descendants(matching: .any)["picker.parameter.0"].waitForExistence(timeout: 10),
            "`&kp W` takes a key, so a usage editor is offered for the newly selected key"
        )

        // Criterion 5: ⌘Z writes the prior binding back. Clicking the keycap first
        // takes focus out of the search field, so ⌘Z is the editor's undo rather
        // than the text field's.
        app.buttons["keymap.key.0"].click()
        waitForValue(app.staticTexts["picker.current"], "KEY")
        app.typeKey("z", modifierFlags: .command)

        waitForLabel(app.buttons["keymap.key.0"], "Key 0, Q, KP, Key Press")

        // And ⇧⌘Z writes the edit again.
        app.typeKey("z", modifierFlags: [.command, .shift])
        waitForLabel(app.buttons["keymap.key.0"], "Key 0, KEY, ML, Momentary Layer")
    }

    /// The picker says so, in the panel, when nothing matches — rather than an
    /// empty panel that looks like a bug.
    @MainActor
    func testASearchThatMatchesNothingSaysSo() throws {
        let app = startDemoWithCanvas()

        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(app.staticTexts["picker.title"].waitForExistence(timeout: 10))

        let search = app.textFields["picker.search"]
        search.click()
        search.typeText("zzz")

        XCTAssertTrue(app.staticTexts["picker.no-match"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["picker.behaviour.0"].exists)
    }
}
