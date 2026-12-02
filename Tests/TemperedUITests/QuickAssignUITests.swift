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
/// One method, because it is one flow: the picker is opened, searched, used to
/// write, undone and redone, and then searched to nothing — all on the selection
/// that the first click made. A second launch to type a third search term bought
/// no extra assertion.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for
/// XCUITest on macOS.
final class QuickAssignUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Launches straight into Demo Mode against the Temper and waits for the
    /// canvas. `UITestSupport.demoArgument` is the app's own UI test affordance,
    /// not a second connect path: the same `startDemo`, the same handshake.
    @MainActor
    private func startDemoWithCanvas() -> XCUIApplication {
        let app = XCUIApplication.demo("temper")

        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.key.0"], timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )
        XCTAssertTrue(app.staticTexts["demo.banner"].exists, "Demo Mode always shows its banner")
        return app
    }

    /// A keycap's accessibility **value**: the binding it currently carries.
    ///
    /// Ticket 22 moved the binding out of the label and into the value, so a
    /// keycap's name stays its identity (`Key 0, row 1 of 4`) while a write changes
    /// its state. A test that read the label for the binding would read the key's
    /// name and assert nothing.
    private func binding(_ element: XCUIElement) -> String {
        (element.value as? String) ?? ""
    }

    // MARK: - Criteria 1, 3, 4 and 5 in one pass

    @MainActor
    func testQuickAssignRelabelsAdvancesAndUndoRestores() throws {
        let app = startDemoWithCanvas()

        // Key 0 starts as `&kp Q` on the base layer.
        XCTAssertEqual(binding(app.buttons["keymap.key.0"]), "Q, KP, Key Press", "key 0 starts as `&kp Q`")
        XCTAssertFalse(app.buttons["picker.behaviour.3"].exists, "the picker is closed until a key is selected")

        // Criterion 1: selecting a key opens the picker, grouped and searchable.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["picker.title"], timeout: 10),
            "selecting a key opens the Behaviour Picker in the bottom panel"
        )
        XCTAssertTrue(app.staticTexts["picker.group.Key"].exists, "behaviours that ask for a key are grouped together")
        XCTAssertTrue(app.staticTexts["picker.group.Layer"].exists)
        XCTAssertTrue(app.buttons["picker.behaviour.0"].exists, "`Key Press` is listed by the device's display name")

        let search = app.textFields["picker.search"]
        search.click()
        search.typeText("momentary")

        XCTAssertTrue(waitUntilExists(app.buttons["picker.behaviour.3"], timeout: 10))
        XCTAssertFalse(app.buttons["picker.behaviour.0"].exists, "the search filters the list")

        // Criterion 3 and 4: one click writes, the keycap relabels, the selection
        // advances to the next key in row order.
        app.buttons["picker.behaviour.3"].click()

        // The value is the binding plus ticket 07's mark: a &mo is a layer key as soon
        // as it is written, and the mark is derived from the same document the label is.
        let momentary = "KEY, ML, Momentary Layer, holds KEY open while held"
        XCTAssertTrue(waitUntilValue(app.buttons["keymap.key.0"], is: momentary))
        XCTAssertTrue(waitUntilValue(app.staticTexts["keymap.selection"], is: "Key 1, W, KP, Key Press"))
        XCTAssertFalse(app.staticTexts["keymap.write.inflight"].exists, "the write has landed")

        // Criterion 1 and 2 again for the key the picker has moved to: the
        // parameter area is generated for whatever the selected key carries.
        XCTAssertTrue(
            waitUntilExists(app.descendants(matching: .any)["picker.parameter.0"], timeout: 10),
            "`&kp W` takes a key, so a usage editor is offered for the newly selected key"
        )

        // Criterion 5: ⌘Z writes the prior binding back. Clicking the keycap first
        // takes focus out of the search field, so ⌘Z is the editor's undo rather
        // than the text field's.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(waitUntilValue(app.staticTexts["picker.current"], is: "KEY"))
        app.typeKey("z", modifierFlags: .command)

        XCTAssertTrue(waitUntilValue(app.buttons["keymap.key.0"], is: "Q, KP, Key Press"))

        // And ⇧⌘Z writes the edit again.
        app.typeKey("z", modifierFlags: [.command, .shift])
        XCTAssertTrue(waitUntilValue(app.buttons["keymap.key.0"], is: momentary))

        // The picker says so, in the panel, when nothing matches — rather than an
        // empty panel that looks like a bug. Same selection, same picker, a search
        // that finds nothing.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(waitUntilExists(app.staticTexts["picker.title"], timeout: 10))
        search.click()
        app.typeKey("a", modifierFlags: .command)
        search.typeText("zzz")

        XCTAssertTrue(waitUntilExists(app.staticTexts["picker.no-match"], timeout: 10))
        XCTAssertFalse(app.buttons["picker.behaviour.0"].exists)
    }
}
