import XCTest

/// The Combos route in Demo Mode, driven the way the ticket's criteria are written:
/// the empty state tells the truth about a sparse pool, a chord is picked on the
/// keyboard's own Physical Layout, a binding is picked in the Behaviour Picker's
/// vocabulary, the combo appears in the slot the keyboard gave it, it can be edited
/// in place, and it can be removed again.
///
/// Demo Mode only (AGENTS.md: UI tests target the Synthetic Device, never hardware).
/// Every assertion is on an accessibility identifier attached to an individual
/// element, never to a container: a SwiftUI container's identifier is inherited by
/// its children and would clobber theirs.
///
/// One method, because it is one flow. The half this route is *about* — that an
/// invalid combination is refused before a frame is written, that a gap in the pool
/// is never listed as a row, that an edit persists — is pinned against the real
/// client and the real device in `CombosModelTests` and `ComboValidationTests`, where
/// it costs milliseconds instead of an app launch.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for XCUITest
/// on macOS.
final class CombosUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A static text's string on macOS: SwiftUI publishes a `Text`'s string as the
    /// element's accessibility *value*, not its label.
    private func string(_ element: XCUIElement) -> String {
        (element.value as? String) ?? element.label
    }

    private func attachScreenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Criteria 1, 2, 3 and 5 in one pass

    @MainActor
    func testTheEmptyStateIsTruthfulAndACombosRoundTripWorks() throws {
        let app = XCUIApplication.demo("temper")

        // The route opens because the *device* proved the fork's subsystem at
        // connect — the same Capability Probe a real keyboard gets.
        let combosRow = app.staticTexts["route.combos.title"]
        XCTAssertTrue(
            waitUntilExists(combosRow, timeout: 30),
            "Demo Mode opens the shell under its banner, and the Temper opens the Combos route"
        )
        XCTAssertTrue(app.staticTexts["demo.banner"].exists, "Demo Mode always shows its banner")
        combosRow.click()

        let occupancy = app.staticTexts["combos.pool.occupancy"]
        XCTAssertTrue(
            waitUntilExists(occupancy, timeout: 30),
            "the route reads combos.get_combos and the Physical Layout when it opens"
        )

        // Criterion 1 and 2: a fresh Temper has no combos, and the route says so in
        // the keyboard's own numbers rather than showing a blank pane.
        XCTAssertEqual(string(occupancy), "0 of 64 combo slots in use")
        XCTAssertEqual(string(app.staticTexts["combos.pool.indices"]), "none", "no slot is occupied")
        XCTAssertEqual(string(app.staticTexts["combos.pool.max-keys"]), "4 keys per combo")
        XCTAssertTrue(app.staticTexts["combos.empty"].exists)
        XCTAssertEqual(
            string(app.staticTexts["combos.empty"]),
            "This keyboard has no combos.",
            "the empty state says the keyboard has none"
        )
        attachScreenshot("combos-route-empty", app)

        // Criterion 2: it offers the first one.
        app.buttons["combos.empty.add"].click()

        let title = app.staticTexts["combos.draft.title"]
        XCTAssertTrue(waitUntilExists(title, timeout: 20), "the empty state's offer opens a form")
        XCTAssertEqual(string(title), "New combo")
        XCTAssertEqual(string(app.staticTexts["combos.draft.positions"]), "none yet")
        XCTAssertEqual(string(app.staticTexts["combos.draft.binding"]), "no binding chosen yet")
        XCTAssertFalse(app.buttons["combos.editor.save"].isEnabled, "an empty form writes nothing")

        // Criterion 3, positions: the chord is picked on the keyboard's own Physical
        // Layout, not typed as numbers. Key 0 and key 1 are its first two keycaps.
        app.buttons["combos.position.0"].click()
        app.buttons["combos.position.1"].click()
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["combos.draft.positions"], is: "0, 1"),
            "the two clicked keycaps are the chord"
        )

        // Criterion 3, binding: the Behaviour Picker's own vocabulary. `Key Press` is
        // the keyboard's first behaviour and its parameter starts at the domain's
        // floor, so the sentence reads "A".
        XCTAssertTrue(app.staticTexts["combos.draft.parameters.none"].exists)
        let keyPress = app.buttons["combos.draft.behaviour.0"]
        XCTAssertTrue(waitUntilExists(keyPress, timeout: 10), "the picker lists the behaviours the keyboard described")
        keyPress.click()

        XCTAssertTrue(
            waitUntilValue(app.staticTexts["combos.draft.binding"], is: "A"),
            "the chosen binding is read back in plain English"
        )
        XCTAssertTrue(
            waitUntilExists(app.descendants(matching: .any)["combos.draft.parameter.0"], timeout: 10),
            "and its parameter editor is generated from the keyboard's metadata"
        )
        XCTAssertTrue(app.buttons["combos.editor.save"].isEnabled, "a complete, valid combo may be written")
        attachScreenshot("combos-add-filled", app)

        // Criterion 5: the write lands, and the slot carries its identity.
        app.buttons["combos.editor.save"].click()
        XCTAssertTrue(waitUntilGone(title, timeout: 20), "an accepted write closes the form")

        XCTAssertTrue(
            waitUntilValue(occupancy, is: "1 of 64 combo slots in use"),
            "the pool re-read after the write is the keyboard's answer"
        )
        XCTAssertTrue(waitUntilValue(app.staticTexts["combos.pool.indices"], is: "0"))
        XCTAssertEqual(string(app.staticTexts["combos.row.0.slot"]), "slot 0", "the index is the identity")
        XCTAssertEqual(string(app.staticTexts["combos.row.0.positions"]), "keys 0, 1")
        XCTAssertEqual(string(app.staticTexts["combos.row.0.binding"]), "A")
        XCTAssertEqual(
            string(app.staticTexts["combos.row.0.settings"]),
            "50 ms window · every layer · prior idle 0 ms · slow release off",
            "the settings the firmware does not check are read back as they were written"
        )
        attachScreenshot("combos-route-filled", app)

        // Criterion 5, editing: the same form opens on the combo that is already in the
        // slot, filled in from what the keyboard reported rather than from a local
        // guess, and a change made there goes through the same validation a new one
        // goes through.
        app.buttons["combos.row.0.edit"].click()
        XCTAssertTrue(waitUntilExists(title, timeout: 20), "Edit opens the form on the combo in that slot")
        XCTAssertEqual(string(title), "Editing slot 0")
        XCTAssertEqual(
            string(app.staticTexts["combos.draft.positions"]),
            "0, 1",
            "the form is pre-filled with the chord the keyboard holds"
        )
        XCTAssertEqual(string(app.staticTexts["combos.draft.binding"]), "A")
        XCTAssertTrue(app.buttons["combos.editor.save"].isEnabled, "a combo that is already legal may be saved")

        app.buttons["combos.position.2"].click()
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["combos.draft.positions"], is: "0, 1, 2"),
            "a third keycap extends the chord"
        )
        app.buttons["combos.editor.save"].click()

        XCTAssertTrue(waitUntilGone(title, timeout: 20), "an accepted edit closes the form")
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["combos.row.0.positions"], is: "keys 0, 1, 2"),
            "the row re-read from the keyboard shows the chord the edit wrote"
        )
        XCTAssertEqual(string(app.staticTexts["combos.row.0.binding"]), "A", "a positions-only edit leaves the binding alone")
        XCTAssertTrue(
            waitUntilValue(occupancy, is: "1 of 64 combo slots in use"),
            "an edit occupies no extra slot"
        )

        // Criterion 5, the other half: removing a combo persists, and the slot goes
        // back to being empty — which the empty state says again.
        app.buttons["combos.row.0.remove"].click()

        XCTAssertTrue(
            waitUntilExists(app.staticTexts["combos.empty"], timeout: 20),
            "removing the only combo leaves an empty pool"
        )
        XCTAssertTrue(waitUntilValue(occupancy, is: "0 of 64 combo slots in use"))
        XCTAssertEqual(string(app.staticTexts["combos.pool.indices"]), "none")
    }
}
