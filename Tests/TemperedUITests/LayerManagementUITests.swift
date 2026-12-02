import XCTest

/// Layers on Demo Mode: create one from the keyboard's Reserved Layers, watch it
/// appear in the strip and become the layer on screen, bind a key on it, then remove
/// it behind the confirm that names what it drops.
///
/// One method, because it is one flow and every step of it is the ticket's own
/// criteria: the strip is the layer list, the create control is the bound the keyboard
/// reports, the picker is the editor that edits a created layer, and the confirm is
/// what stands in front of the destructive verb. A second launch would buy no extra
/// assertion and about twenty seconds of suite time.
///
/// The counts and codes are pinned in `LayerManagementTests`, against the device.
/// What this proves is that the *view* reflects them: the chip the strip gains, the
/// footer's active layer, the headroom read-out, and the fact that removal is a
/// confirm rather than a click.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for XCUITest
/// on macOS.
final class LayerManagementUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A static text's string on macOS: SwiftUI publishes a `Text`'s string as the
    /// element's accessibility *value*, not its label (a `Button` publishes its label).
    private func string(_ element: XCUIElement) -> String {
        (element.value as? String) ?? element.label
    }

    @MainActor
    func testCreatingALayerBindingItAndRemovingItBehindAConfirm() throws {
        let app = XCUIApplication.demo("temper")

        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.key.0"], timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )
        XCTAssertTrue(app.staticTexts["demo.banner"].exists, "Demo Mode always shows its banner")

        // What the keyboard reports: seven bound layers and four Reserved Layers of
        // headroom.
        XCTAssertEqual(string(app.staticTexts["keymap.layers.available"]), "4 free")

        // The base layer is not offered for removal — the keyboard will not let it go.
        XCTAssertTrue(app.buttons["keymap.layers.remove"].exists)
        XCTAssertFalse(
            app.buttons["keymap.layers.remove"].isEnabled,
            "the base layer cannot be removed, so the remove control is not offered for it"
        )

        // Criterion 1: a layer is created while the keyboard reports room. It claims a
        // Reserved Layer, appears in the strip, and becomes the layer on screen.
        app.buttons["keymap.layers.create"].click()

        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.layer.7"], timeout: 10),
            "a created layer appears in the strip"
        )
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["keymap.active-layer"], is: "Layer 7"),
            "a created layer becomes the selected one"
        )
        XCTAssertTrue(
            waitUntilExists(app.descendants(matching: .any)["keymap.canvas.layer.7"], timeout: 10),
            "the canvas draws the layer that was created"
        )
        XCTAssertTrue(waitUntilValue(app.staticTexts["keymap.layers.available"], is: "3 free"))
        XCTAssertTrue(
            app.buttons["keymap.layers.remove"].isEnabled,
            "a created layer can be removed, so the control is offered for it"
        )

        // Criterion 3: the new layer is editable, through the same Behaviour Picker as
        // any other layer. Its keys start as `&none`.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(waitUntilExists(app.staticTexts["picker.title"], timeout: 10), "the picker opens on the new layer")
        XCTAssertEqual(
            app.buttons["keymap.key.0"].value as? String,
            "NONE, None",
            "the new layer's keys start as `&none`, which is the keycap's value"
        )

        // Searched rather than scrolled: the row for `&mo` is below the panel's fold,
        // and the search is how the existing Quick-assign test reaches it.
        let search = app.textFields["picker.search"]
        search.click()
        search.typeText("momentary")
        XCTAssertTrue(waitUntilExists(app.buttons["picker.behaviour.3"], timeout: 10))
        app.buttons["picker.behaviour.3"].click()
        XCTAssertTrue(
            // The value also carries ticket 07's mark: writing a &mo turns the key into
            // a layer key in the same redraw, so the mark is derived from the write
            // rather than from anything the client remembers separately.
            waitUntilValue(
                app.buttons["keymap.key.0"],
                is: "KEY, ML, Momentary Layer, holds KEY open while held"
            ),
            "the binding was written to the layer the client created"
        )

        // Criterion 2: removal is behind a confirm — clicking the control asks first,
        // and the confirm says which layer goes.
        app.buttons["keymap.layers.remove"].click()
        XCTAssertTrue(
            waitUntilExists(app.buttons["Remove layer"], timeout: 10),
            "removing a layer asks first"
        )
        app.buttons["Remove layer"].click()

        XCTAssertTrue(waitUntilGone(app.buttons["keymap.layer.7"], timeout: 10), "the layer is gone from the strip")
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["keymap.active-layer"], is: "KEY"),
            "the canvas falls back to the base layer"
        )
        XCTAssertTrue(waitUntilValue(app.staticTexts["keymap.layers.available"], is: "4 free"))
    }
}
