import XCTest

/// The right rail in Demo Mode: the Physical Layout the canvas is drawn against, the three
/// document verbs, and the fact that the destructive one is not the same control as
/// **Discard Unsaved Changes**.
///
/// One method, because it is one screen and one question — "is the rail the spec's IA says
/// it is?" — and because an XCUITest launch is what costs the suite its seconds.
///
/// What this cannot prove, and does not pretend to: the native save and open panels. An
/// `NSSavePanel` is not drivable from XCUITest, so the two verbs are asserted to be on
/// screen, enabled and separately identified, and everything behind them — the document's
/// bytes, the refusal list, the applied outcome, the reset against the Synthetic Temper — is
/// pinned in `DocumentRailTests` against the same code the verbs call.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for XCUITest on
/// macOS.
final class RightRailUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A static text's string on macOS: SwiftUI publishes a `Text`'s string as the element's
    /// accessibility *value*, not its label (a `Button` publishes its label).
    private func string(_ element: XCUIElement) -> String {
        (element.value as? String) ?? element.label
    }

    @MainActor
    func testTheRailListsThePhysicalLayoutAndTheThreeDocumentVerbsApartFromDiscard() throws {
        let app = XCUIApplication.demo("temper")

        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.key.0"], timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )

        // Criterion 1's control, on screen: the layout the keyboard reports, by the
        // keyboard's own display name — the same name the canvas's footer prints.
        let drawingLayout = string(app.staticTexts["keymap.layout-name"])
        let layout = app.buttons["rail.layout.option.0"]
        XCTAssertTrue(
            waitUntilExists(layout, timeout: 15),
            "the rail lists the Physical Layout the keyboard reported"
        )
        XCTAssertTrue(
            layout.label.contains(drawingLayout),
            "the selector names the layout the canvas draws (\(drawingLayout)), not a second name: \(layout.label)"
        )
        XCTAssertFalse(
            layout.isEnabled,
            "the active layout is a state, not a click: a switch is only offered for a layout that is not active"
        )

        // A keyboard that reports one layout is said to report one layout — the control does
        // not fake a choice.
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["rail.layout.note"], timeout: 10),
            "the rail says what a single reported layout means"
        )
        XCTAssertTrue(
            string(app.staticTexts["rail.layout.note"]).contains("one Physical Layout"),
            string(app.staticTexts["rail.layout.note"])
        )

        // Criterion 2's two verbs, and criterion 3's one, all in the rail.
        XCTAssertTrue(app.buttons["rail.export"].isEnabled, "Export is offered on an unlocked session")
        XCTAssertTrue(app.buttons["rail.import"].isEnabled, "and so is Import")
        XCTAssertTrue(app.buttons["rail.reset"].exists, "Reset is the rail's destructive verb")

        // Criterion 3: Reset asks first, strongly, and the sheet offers Export **before** the
        // destructive button — the export is what makes the verb reversible.
        app.buttons["rail.reset"].click()
        XCTAssertTrue(
            waitUntilExists(app.buttons["Restore Stock Settings"], timeout: 10),
            "Reset is behind a confirmation rather than a click"
        )
        XCTAssertTrue(
            app.buttons["Export First…"].exists,
            "the confirmation offers Export, before the button that replaces the state"
        )
        XCTAssertTrue(
            app.staticTexts.containing(
                NSPredicate(format: "value BEGINSWITH %@ OR label BEGINSWITH %@", "Export first", "Export first")
            ).firstMatch.exists,
            "and says so in words: the Export is what stands between a person and an unrecoverable reset"
        )
        app.buttons["Cancel"].click()
        XCTAssertTrue(
            waitUntilGone(app.buttons["Restore Stock Settings"], timeout: 10),
            "Cancel closes the confirmation and restores nothing"
        )

        // Criterion 4: **Discard Unsaved Changes** is a different control, in different
        // words, with a different effect — it reloads what NVS holds and does not restore
        // Stock Settings. It appears with the changes it drops, and the rail's Reset stays
        // where it was.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(waitUntilExists(app.staticTexts["picker.title"], timeout: 10), "selecting a key opens the picker")

        let search = app.textFields["picker.search"]
        search.click()
        search.typeText("momentary")
        XCTAssertTrue(waitUntilExists(app.buttons["picker.behaviour.3"], timeout: 10))
        app.buttons["picker.behaviour.3"].click()

        XCTAssertTrue(
            waitUntilExists(app.staticTexts["unsaved.indicator"], timeout: 15),
            "the keyboard's unsaved-changes announcement should raise the bar"
        )
        XCTAssertTrue(app.buttons["unsaved.discard"].exists, "Discard Unsaved Changes is offered whenever changes exist")
        XCTAssertTrue(app.buttons["rail.reset"].exists, "and the rail's Reset is a separate control, still there")
        XCTAssertNotEqual(
            app.buttons["rail.reset"].label,
            app.buttons["unsaved.discard"].label,
            "the two destructive verbs are separately identified and separately worded"
        )

        // Evidence for the review: the rail, the bar with its Discard, and the Reset, at the
        // one moment both controls are on screen.
        let evidence = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        evidence.name = "right rail, Discard bar and Reset"
        evidence.lifetime = .keepAlways
        add(evidence)
    }
}
