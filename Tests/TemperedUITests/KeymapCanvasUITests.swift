import XCTest

/// The Keymap canvas on Demo Mode — the one full editor a test can drive without
/// hardware.
///
/// These tests assert on the accessibility tree, not on pixels: how many keycaps
/// exist, what the layer strip lists, what a keycap publishes as its label, and
/// the canvas's layer-encoding identifier. That is what makes "selecting a layer
/// changed what is drawn" a statement a test can make at all — a screenshot
/// comparison would fail on the first font substitution and prove less.
///
/// What they deliberately do not assert is geometry: exact keycap frames belong
/// to `KeyGeometryTests`, where the corners are pinned to hand-worked numbers
/// from the devicetree rather than to whatever the window server reports.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for
/// XCUITest on macOS.
final class KeymapCanvasUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A static text's string on macOS: SwiftUI publishes a `Text`'s string as the
    /// element's accessibility *value*, not its label (a `Button` publishes its
    /// label). Reading the wrong one is how a test passes while asserting nothing.
    private func string(_ element: XCUIElement) -> String {
        (element.value as? String) ?? element.label
    }

    /// Launches the app and starts Demo Mode against the Temper, then waits for
    /// the canvas.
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

    /// The canvas's own element for the layer it is drawing.
    ///
    /// The identifier encodes the layer, which is what lets a test assert that a
    /// strip click changed what is drawn. Matched by any element type: a canvas
    /// container is a group in the accessibility tree, and pinning the test to
    /// the type of an implementation detail is how such a test breaks for no
    /// reason.
    private func canvas(_ app: XCUIApplication, layer: UInt32) -> XCUIElement {
        app.descendants(matching: .any)["keymap.canvas.layer.\(layer)"]
    }

    /// Waits for a static text's value to become `expected`.
    private func waitForValue(_ element: XCUIElement, _ expected: String, timeout: TimeInterval = 10) {
        let matched = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", expected),
            object: element
        )
        wait(for: [matched], timeout: timeout)
    }

    // MARK: - Criterion 1: the Temper's keys, from the device's own layout

    @MainActor
    func testTheCanvasDrawsTheTempersThirtySixKeycaps() throws {
        let app = startDemoWithCanvas()

        let keycaps = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'keymap.key.'"))
        XCTAssertEqual(keycaps.count, 36, "the Temper reports 36 key positions, so the canvas draws 36 keycaps")

        // The four rotated thumb keys are drawn too — a canvas that dropped the
        // keys it found hard would still have 32 and pass a looser count.
        for position in [0, 30, 31, 32, 33, 34, 35] {
            XCTAssertTrue(
                app.buttons["keymap.key.\(position)"].exists,
                "key \(position) should be on the canvas"
            )
        }
        XCTAssertFalse(app.buttons["keymap.key.36"].exists, "there is no 37th key position")

        // The facts under the canvas come from the device: the layout's name, its
        // key count, and the layer on screen.
        XCTAssertEqual(string(app.staticTexts["keymap.layout-name"]), "Default Layout")
        XCTAssertEqual(string(app.staticTexts["keymap.active-layer"]), "KEY")
        XCTAssertEqual(string(app.staticTexts["keymap.selection"]), "Click a key to select it.")
    }

    /// Every keycap carries an identifier and a spoken label — the basics ticket
    /// 22's rotors will build on. The labels are the device's binding, not a
    /// guess: `&kp Q` on the base layer, `&mt LEFT_GUI A` on the home row.
    @MainActor
    func testEveryKeycapHasAnAccessibilityIdentifierAndLabel() throws {
        let app = startDemoWithCanvas()

        for position in 0..<36 {
            let keycap = app.buttons["keymap.key.\(position)"]
            XCTAssertTrue(keycap.exists, "key \(position) must have the identifier keymap.key.\(position)")
            XCTAssertFalse(keycap.label.isEmpty, "key \(position) must have an accessibility label")
            XCTAssertTrue(
                keycap.label.hasPrefix("Key \(position), "),
                "key \(position)'s label should name its position: got \(keycap.label)"
            )
        }

        XCTAssertEqual(app.buttons["keymap.key.0"].label, "Key 0, Q, KP, Key Press")
        XCTAssertEqual(app.buttons["keymap.key.10"].label, "Key 10, A, MT LGUI, Mod Tap")
        XCTAssertEqual(app.buttons["keymap.key.30"].label, "Key 30, ESC, LT CTL, Layer Tap")
    }

    // MARK: - Criterion 4: the layer strip, by display name

    @MainActor
    func testTheLayerStripListsTheBoundLayersByDisplayName() throws {
        let app = startDemoWithCanvas()

        let expected = ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"]
        for (index, name) in expected.enumerated() {
            let chip = app.buttons["keymap.layer.\(index)"]
            XCTAssertTrue(chip.waitForExistence(timeout: 10), "layer \(index) should be in the strip")
            XCTAssertEqual(chip.label, name, "the strip lists the display name the device reported")
        }
        XCTAssertFalse(app.buttons["keymap.layer.7"].exists, "the four Reserved Layers are not bound layers")

        // The keyboard's remaining headroom, in the keyboard's own number.
        XCTAssertEqual(string(app.staticTexts["keymap.layers.available"]), "4 free")
    }

    // MARK: - Criterion 4: selecting a layer redraws its bindings

    @MainActor
    func testSelectingALayerRedrawsItsBindings() throws {
        let app = startDemoWithCanvas()

        // The base layer first: key 0 is `&kp Q`, key 10 is `&mt LEFT_GUI A`.
        XCTAssertTrue(canvas(app, layer: 0).waitForExistence(timeout: 10), "the canvas names the layer it is drawing")
        XCTAssertEqual(app.buttons["keymap.key.0"].label, "Key 0, Q, KP, Key Press")
        XCTAssertEqual(app.buttons["keymap.key.10"].label, "Key 10, A, MT LGUI, Mod Tap")

        // NAV: key 0 is `&studio_unlock`, key 5 is `&none`, key 10 is `&kp LEFT_GUI`.
        app.buttons["keymap.layer.2"].click()

        XCTAssertTrue(
            canvas(app, layer: 2).waitForExistence(timeout: 10),
            "the canvas's identifier must encode the layer it is drawing"
        )
        XCTAssertFalse(canvas(app, layer: 0).exists, "only one layer is on screen at a time")
        waitForValue(app.staticTexts["keymap.active-layer"], "NAV")
        XCTAssertEqual(app.buttons["keymap.key.0"].label, "Key 0, STUDIO UNLOCK, Studio Unlock")
        XCTAssertEqual(app.buttons["keymap.key.5"].label, "Key 5, NONE, None")
        XCTAssertEqual(app.buttons["keymap.key.10"].label, "Key 10, LGUI, KP, Key Press")
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'keymap.key.'")).count, 36,
            "a redraw keeps every key position, whatever the layer binds"
        )

        // Back to the base layer: the same key says the base layer's binding again.
        app.buttons["keymap.layer.0"].click()
        XCTAssertTrue(canvas(app, layer: 0).waitForExistence(timeout: 10))
        waitForValue(app.staticTexts["keymap.active-layer"], "KEY")
        XCTAssertEqual(app.buttons["keymap.key.0"].label, "Key 0, Q, KP, Key Press")
    }

    // MARK: - Criterion 3: zoom, without losing the layout

    @MainActor
    func testZoomControlsScaleTheCanvasAndKeepEveryKey() throws {
        let app = startDemoWithCanvas()

        let readout = app.staticTexts["keymap.zoom.readout"]
        XCTAssertEqual(string(readout), "100%", "a freshly opened canvas is fitted to the window")

        let before = app.buttons["keymap.key.0"].frame

        app.buttons["keymap.zoom.in"].click()
        waitForValue(readout, "125%")

        let after = app.buttons["keymap.key.0"].frame
        XCTAssertGreaterThan(
            after.width, before.width,
            "zooming in must draw the keys bigger (was \(before.width), now \(after.width))"
        )
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'keymap.key.'")).count, 36,
            "zoom must not lose keys off the canvas"
        )

        app.buttons["keymap.zoom.out"].click()
        waitForValue(readout, "100%")

        app.buttons["keymap.zoom.in"].click()
        app.buttons["keymap.zoom.in"].click()
        waitForValue(readout, "156%")
        app.buttons["keymap.zoom.reset"].click()
        waitForValue(readout, "100%", timeout: 5)
    }

    // MARK: - Ticket 11: the binding in plain English

    /// Selecting a key says what its binding *means*, beside the short keycap
    /// label: the sentence is derived from the device's own behaviour metadata
    /// (`BindingPhrase`), so a layer-tap reads as a hold and a tap, and a plain
    /// key press reads as the key it presses.
    ///
    /// The expected sentences are written out by hand — they are what the
    /// Synthetic Temper's keymap and behaviour table add up to, not what the
    /// implementation computes.
    @MainActor
    func testSelectingAKeyShowsItsBindingInPlainEnglish() throws {
        let app = startDemoWithCanvas()

        XCTAssertFalse(
            app.staticTexts["keymap.selection.phrase"].exists,
            "nothing is selected yet, so there is no sentence to show"
        )

        // Key 30 is `&lt 1 ESCAPE` on the base layer: the CTL layer is held, the
        // key tapped.
        app.buttons["keymap.key.30"].click()
        XCTAssertTrue(
            app.staticTexts["keymap.selection.phrase"].waitForExistence(timeout: 10),
            "selecting a key names its binding in the footer"
        )
        waitForValue(
            app.staticTexts["keymap.selection.phrase"],
            "Layer Tap: Hold = CTL, Tap = Escape"
        )

        // The Behaviour Picker reads the same sentence back, from the same
        // metadata its parameter editors are generated from.
        XCTAssertEqual(
            string(app.staticTexts["picker.phrase"]),
            "Layer Tap: Hold = CTL, Tap = Escape"
        )

        // A plain key press reads as the key, by its HID usage name.
        app.buttons["keymap.key.0"].click()
        waitForValue(app.staticTexts["keymap.selection.phrase"], "Q")

        // And a mod-tap says which modifier is held and which key is tapped.
        app.buttons["keymap.key.10"].click()
        waitForValue(
            app.staticTexts["keymap.selection.phrase"],
            "Mod Tap: Hold = Left GUI, Tap = A"
        )
    }
}
