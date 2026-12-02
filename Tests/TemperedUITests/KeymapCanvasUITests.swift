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
/// Two test methods, not five, because there are two things to prove and one
/// screen to prove them on: the canvas *draws* the device's layout (every keycap,
/// every spoken label, the layer strip), and the canvas *responds* to the two
/// controls over it (a layer click redraws, zoom keeps every key). Splitting
/// those further bought five app launches and no extra assertion. A third
/// method carries ticket 11's own assertion — that selecting a key says what its
/// binding *means* — because it is a third thing, not a step of either flow.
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

    /// A keycap's accessibility **value** — the binding it currently carries.
    ///
    /// Ticket 22 moved the binding here from the label: a keycap's label is its
    /// identity (`Key 10, row 2 of 4`) and its value is what activating it with a
    /// behaviour writes. A test that read the label for the binding would now read
    /// the key's name and pass on nothing.
    private func binding(_ element: XCUIElement) -> String {
        (element.value as? String) ?? ""
    }

    /// Launches straight into Demo Mode against the Temper and waits for the
    /// canvas.
    ///
    /// `UITestSupport.demoArgument` is the app's own UI test affordance: the same
    /// `startDemo` the connect screen's button calls, so the session, the probe
    /// and the keymap read are the real ones. The connect screen itself is
    /// asserted by `AppShellUITests`, on an ordinary launch.
    @MainActor
    private func startDemoWithCanvas() -> XCUIApplication {
        let app = XCUIApplication.demo("temper")

        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.key.0"], timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )
        // The banner is above the routes, so it cannot lag the canvas; asserting
        // it here is the cheap read that a screenshot cannot do for us.
        XCTAssertTrue(app.staticTexts["demo.banner"].exists, "Demo Mode always shows its banner")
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

    /// Every keycap, in position order, from one query.
    private func keycaps(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'keymap.key.'"))
    }

    // MARK: - Criterion 1: the Temper's keys, from the device's own layout

    @MainActor
    func testTheCanvasDrawsTheDeviceLayoutAndItsLayerStrip() throws {
        let app = startDemoWithCanvas()

        XCTAssertEqual(keycaps(app).count, 36, "the Temper reports 36 key positions, so the canvas draws 36 keycaps")
        XCTAssertFalse(app.buttons["keymap.key.36"].exists, "there is no 37th key position")

        // The facts under the canvas come from the device: the layout's name, its
        // key count, and the layer on screen.
        XCTAssertEqual(string(app.staticTexts["keymap.layout-name"]), "Default Layout")
        XCTAssertEqual(string(app.staticTexts["keymap.active-layer"]), "KEY")
        XCTAssertEqual(string(app.staticTexts["keymap.selection"]), "Select a key to see its binding.")

        // Criterion 1 and 5 (ticket 22): the canvas's accessibility **structure** —
        // every keycap publishes an identity as its label, the binding it carries as
        // its value, and the canvas publishes the layer it is drawing. VoiceOver's
        // custom actions and rotors have no XCUITest surface, so their membership is
        // pinned in `KeymapAccessibilityTests` and this asserts what the tree shows.
        //
        // Read from one query rather than 36 lookups: `allElementsBoundByIndex`
        // returns the keycaps in the accessibility tree's order, which is not
        // position order, so they are collected by identifier before being checked.
        let all = keycaps(app).allElementsBoundByIndex
        var labelsByIdentifier: [String: String] = [:]
        var valuesByIdentifier: [String: String] = [:]
        for keycap in all {
            labelsByIdentifier[keycap.identifier] = keycap.label
            valuesByIdentifier[keycap.identifier] = string(keycap)
        }

        // The identifiers, exactly: a renamed or missing keycap fails here, and
        // names itself.
        let expectedIdentifiers = Set((0..<36).map { "keymap.key.\($0)" })
        XCTAssertEqual(
            Set(labelsByIdentifier.keys), expectedIdentifiers,
            "the canvas publishes exactly keymap.key.0 … keymap.key.35"
        )
        for position in 0..<36 {
            guard let label = labelsByIdentifier["keymap.key.\(position)"] else { continue }
            XCTAssertFalse(label.isEmpty, "key \(position) must have an accessibility label")
            XCTAssertTrue(
                label.hasPrefix("Key \(position), row "),
                "key \(position)'s label should be its identity and the row it is in: got \(label)"
            )
            XCTAssertFalse(
                valuesByIdentifier["keymap.key.\(position)"]?.isEmpty ?? true,
                "key \(position) must publish its binding as its value"
            )
        }

        // The labels are identities, so they do not move when a binding does; the
        // values are the device's own spelling of the binding: `&kp Q` on the base
        // layer, `&mt LEFT_GUI A` on the home row, `&lt 1 ESCAPE` on the thumb fan.
        // A modifier reads in the app's default convention, macOS glyphs — the
        // Settings pane's choice, which `SettingsUITests` switches live.
        XCTAssertEqual(app.buttons["keymap.key.0"].label, "Key 0, row 1 of 4")
        XCTAssertEqual(binding(app.buttons["keymap.key.0"]), "Q, KP, Key Press")
        XCTAssertEqual(app.buttons["keymap.key.10"].label, "Key 10, row 2 of 4")
        XCTAssertEqual(binding(app.buttons["keymap.key.10"]), "A, MT ⌘, Mod Tap")
        XCTAssertEqual(app.buttons["keymap.key.30"].label, "Key 30, row 4 of 4")
        // A layer key's value carries its mark as well as its binding (ticket 07): the
        // badge on the keycap and what VoiceOver hears are one derivation.
        XCTAssertEqual(
            binding(app.buttons["keymap.key.30"]),
            "ESC, LT CTL, Layer Tap, holds CTL open while held"
        )

        // The canvas is one element whose identifier carries the layer it draws and
        // whose label names the layout and the layer.
        XCTAssertEqual(
            canvas(app, layer: 0).label,
            "Keymap canvas, Default Layout, KEY layer",
            "the canvas names what it is drawing, not only where it came from"
        )

        // Selection is a trait, not only a border colour: nothing is selected yet.
        XCTAssertFalse(app.buttons["keymap.key.0"].isSelected)
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(
            waitUntilExists(app.buttons["picker.close"], timeout: 10),
            "selecting a key opens the Behaviour Picker"
        )
        XCTAssertTrue(
            app.buttons["keymap.key.0"].isSelected,
            "a selected keycap tells VoiceOver it is selected"
        )
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["keymap.selection"], is: "Key 0, Q, KP, Key Press"),
            "and its value is still the binding, not the fact that it is selected"
        )
        XCTAssertEqual(
            binding(app.buttons["keymap.key.0"]),
            "Q, KP, Key Press",
            "the binding lives in the value, where a write can change it without renaming the key"
        )

        // The keyboard's way out of a selection is the picker's Done, not the click
        // that made it: clearing the selection is a control, and it is one a Tab can
        // reach.
        app.buttons["picker.close"].click()
        XCTAssertTrue(waitUntilGone(app.buttons["picker.close"], timeout: 10))
        XCTAssertFalse(app.buttons["keymap.key.0"].isSelected, "clearing the selection clears the trait")
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["keymap.selection"], is: "Select a key to see its binding.")
        )

        // Criterion 4: the layer strip, by display name, and the keyboard's
        // remaining headroom in the keyboard's own number.
        let expected = ["KEY", "CTL", "NAV", "NUM", "FUN", "FPS", "FRG"]
        for (index, name) in expected.enumerated() {
            let chip = app.buttons["keymap.layer.\(index)"]
            XCTAssertTrue(waitUntilExists(chip, timeout: 10), "layer \(index) should be in the strip")
            XCTAssertEqual(chip.label, name, "the strip lists the display name the device reported")
        }
        XCTAssertFalse(app.buttons["keymap.layer.7"].exists, "the four Reserved Layers are not bound layers")
        XCTAssertEqual(string(app.staticTexts["keymap.layers.available"]), "4 free")
    }

    // MARK: - Criterion 4: selecting a layer redraws its bindings
    // MARK: - Criterion 3: zoom, without losing the layout

    @MainActor
    func testSelectingALayerRedrawsAndZoomKeepsEveryKey() throws {
        let app = startDemoWithCanvas()

        // The base layer first: key 0 is `&kp Q`, key 10 is `&mt LEFT_GUI A`.
        XCTAssertTrue(waitUntilExists(canvas(app, layer: 0), timeout: 10), "the canvas names the layer it is drawing")
        XCTAssertEqual(binding(app.buttons["keymap.key.0"]), "Q, KP, Key Press")
        XCTAssertEqual(binding(app.buttons["keymap.key.10"]), "A, MT ⌘, Mod Tap")

        // NAV: key 0 is `&studio_unlock`, key 5 is `&none`, key 10 is `&kp LEFT_GUI`.
        app.buttons["keymap.layer.2"].click()

        XCTAssertTrue(
            waitUntilExists(canvas(app, layer: 2), timeout: 10),
            "the canvas's identifier must encode the layer it is drawing"
        )
        XCTAssertFalse(canvas(app, layer: 0).exists, "only one layer is on screen at a time")
        XCTAssertTrue(waitUntilValue(app.staticTexts["keymap.active-layer"], is: "NAV"))
        XCTAssertEqual(binding(app.buttons["keymap.key.0"]), "STUDIO UNLOCK, Studio Unlock")
        XCTAssertEqual(binding(app.buttons["keymap.key.5"]), "NONE, None")
        XCTAssertEqual(binding(app.buttons["keymap.key.10"]), "⌘, KP, Key Press")
        XCTAssertEqual(
            app.buttons["keymap.key.0"].label,
            "Key 0, row 1 of 4",
            "a layer change redraws the binding, not the key's identity"
        )
        XCTAssertEqual(
            keycaps(app).count, 36,
            "a redraw keeps every key position, whatever the layer binds"
        )

        // Back to the base layer: the same key says the base layer's binding again.
        app.buttons["keymap.layer.0"].click()
        XCTAssertTrue(waitUntilExists(canvas(app, layer: 0), timeout: 10))
        XCTAssertTrue(waitUntilValue(app.staticTexts["keymap.active-layer"], is: "KEY"))
        XCTAssertEqual(binding(app.buttons["keymap.key.0"]), "Q, KP, Key Press")

        // Criterion 3: zoom scales the canvas and loses nothing.
        let readout = app.staticTexts["keymap.zoom.readout"]
        XCTAssertEqual(string(readout), "100%", "a freshly opened canvas is fitted to the window")

        let before = app.buttons["keymap.key.0"].frame

        // Criterion 1 (ticket 07): adjacent keycaps are drawn with a gap, and it
        // survives zoom. The accessibility frame is the drawn keycap, so the gap is
        // readable here without a screenshot: keys 0 and 1 are neighbours on the top
        // row, declared 0.06 key units apart, and their drawn edges are further apart
        // than that by the rendering inset.
        let key0 = app.buttons["keymap.key.0"].frame
        let key1 = app.buttons["keymap.key.1"].frame
        XCTAssertGreaterThan(
            key1.minX - key0.maxX,
            1,
            "neighbouring keycaps must show a visible gap (got \(key1.minX - key0.maxX) pt)"
        )

        app.buttons["keymap.zoom.in"].click()
        XCTAssertTrue(waitUntilValue(readout, is: "125%"))

        let after = app.buttons["keymap.key.0"].frame
        XCTAssertGreaterThan(
            after.width, before.width,
            "zooming in must draw the keys bigger (was \(before.width), now \(after.width))"
        )
        XCTAssertEqual(keycaps(app).count, 36, "zoom must not lose keys off the canvas")

        // The inset is proportionate, so the gap grows with the keys instead of
        // disappearing (a fixed gap would be invisible on a zoomed-out canvas).
        XCTAssertGreaterThan(
            app.buttons["keymap.key.1"].frame.minX - app.buttons["keymap.key.0"].frame.maxX,
            key1.minX - key0.maxX,
            "the gap is part of the scale, so zooming in widens it"
        )

        app.buttons["keymap.zoom.out"].click()
        XCTAssertTrue(waitUntilValue(readout, is: "100%"))

        app.buttons["keymap.zoom.in"].click()
        app.buttons["keymap.zoom.in"].click()
        XCTAssertTrue(waitUntilValue(readout, is: "156%"))
        app.buttons["keymap.zoom.reset"].click()
        XCTAssertTrue(waitUntilValue(readout, is: "100%", timeout: 10))
    }

    // MARK: - Ticket 07: layer-key marks and "held open by"

    /// A layer key is marked wherever its binding lives, and viewing a layer a key
    /// holds open makes the strip say which key it is — including when that key lives
    /// on a different layer (FRG is held open by a key on FPS).
    ///
    /// The marks are asserted through the accessibility tree, which is what the tree
    /// carries: the keycap's value (the mark, spoken) and the strip's own copy.
    @MainActor
    func testLayerKeysAreMarkedAndTheStripSaysWhatHoldsTheLayerOpen() throws {
        let app = startDemoWithCanvas()

        // The base layer: four layer-tap thumbs, marked, and nothing holding KEY open.
        XCTAssertEqual(string(app.staticTexts["keymap.layers.markers"]), "4 layer keys")
        XCTAssertFalse(
            app.staticTexts["keymap.layers.held-open"].exists,
            "the base layer is where every keyboard starts, so nothing holds it open"
        )
        XCTAssertEqual(
            binding(app.buttons["keymap.key.31"]),
            "TAB, LT NAV, Layer Tap, holds NAV open while held"
        )

        // Criterion 3: viewing CTL says what put it on screen.
        app.buttons["keymap.layer.1"].click()
        XCTAssertTrue(waitUntilExists(canvas(app, layer: 1), timeout: 10))
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["keymap.layers.held-open"], is: "Held open by Key 30 (Layer Tap)"),
            "the strip names the key that holds the layer being viewed open"
        )
        XCTAssertFalse(
            app.staticTexts["keymap.layers.markers"].exists,
            "CTL's only layer-switching key is a &tog, which latches a layer rather than holding one"
        )

        // A layer key's mark travels with its binding: FRG's key 0 is a plain key press
        // where FPS's key 31 is the &mo that opens FRG.
        app.buttons["keymap.layer.5"].click()
        XCTAssertTrue(waitUntilExists(canvas(app, layer: 5), timeout: 10))
        XCTAssertEqual(string(app.staticTexts["keymap.layers.markers"]), "1 layer key")
        XCTAssertEqual(
            binding(app.buttons["keymap.key.31"]),
            "FRG, ML, Momentary Layer, holds FRG open while held"
        )
        XCTAssertFalse(
            app.staticTexts["keymap.layers.held-open"].exists,
            "FPS is only reached by a &tog, so no key holds it open"
        )

        // FRG is held open by a key that only exists on FPS: the note names it anyway.
        app.buttons["keymap.layer.6"].click()
        XCTAssertTrue(waitUntilExists(canvas(app, layer: 6), timeout: 10))
        XCTAssertTrue(
            waitUntilValue(
                app.staticTexts["keymap.layers.held-open"],
                is: "Held open by Key 31 (Momentary Layer)"
            ),
            "the held-open note is derived across every layer, not only the visible one"
        )

        // Criterion 4: the mark never blocks a rebind. A marked key still selects and
        // still opens the Behaviour Picker — the mark is paint.
        app.buttons["keymap.layer.0"].click()
        XCTAssertTrue(waitUntilExists(canvas(app, layer: 0), timeout: 10))
        app.buttons["keymap.key.30"].click()
        XCTAssertTrue(
            waitUntilExists(app.buttons["picker.close"], timeout: 10),
            "a marked layer key opens the Behaviour Picker like any other key"
        )
        XCTAssertTrue(app.buttons["keymap.key.30"].isSelected)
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
            waitUntilExists(app.staticTexts["keymap.selection.phrase"], timeout: 10),
            "selecting a key names its binding in the footer"
        )
        XCTAssertTrue(
            waitUntilValue(
                app.staticTexts["keymap.selection.phrase"],
                is: "Layer Tap: Hold = CTL, Tap = Escape"
            ),
            "a layer-tap reads as the layer it holds and the key it taps"
        )

        // The Behaviour Picker reads the same sentence back, from the same
        // metadata its parameter editors are generated from.
        XCTAssertEqual(
            string(app.staticTexts["picker.phrase"]),
            "Layer Tap: Hold = CTL, Tap = Escape"
        )

        // A plain key press reads as the key, by its HID usage name.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(waitUntilValue(app.staticTexts["keymap.selection.phrase"], is: "Q"))

        // And a mod-tap says which modifier is held and which key is tapped.
        app.buttons["keymap.key.10"].click()
        XCTAssertTrue(
            waitUntilValue(
                app.staticTexts["keymap.selection.phrase"],
                is: "Mod Tap: Hold = ⌘, Tap = A"
            )
        )
    }
}
