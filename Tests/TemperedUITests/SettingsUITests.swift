import XCTest

/// Ticket 08's critical flow, end to end in Demo Mode: **open the Settings scene
/// with ⌘,, switch the modifier convention, and watch the keycaps on the canvas
/// behind it change.**
///
/// This is the one test that proves the preference is *joined up* rather than
/// merely stored: the pane writes one value, and a keycap that was drawn before the
/// pane opened renders in the new convention without a reconnect, a reload or even
/// a selection. The unit tests pin the three spellings and the persistence; what
/// only a real app can show is that the choice reaches a canvas that is already on
/// screen.
///
/// It asserts on the accessibility tree — a keycap publishes its binding as its
/// value (`KeymapCanvasUITests`) — so nothing here depends on pixels, fonts or where
/// a control happens to be drawn.
///
/// The app is launched with `--ui-test-demo`, which also gives the run a preference
/// domain of its own, cleared at launch (`TemperedSettings.forLaunch`): this test
/// changes a real preference through a real pane, and it must never change this
/// Mac's — nor inherit a convention an interrupted run left behind.
final class SettingsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A keycap's binding, as the canvas publishes it.
    private func binding(_ element: XCUIElement) -> String {
        (element.value as? String) ?? ""
    }

    /// The three rows the pane offers, in the spec's order. Spelled here rather
    /// than imported: a UI test drives the app from outside, so what it clicks is
    /// the pane's own text, not a constant the app could rename without the pane
    /// changing.
    private let conventionTitles = ["Icons (macOS)", "Icons (Windows)", "Text"]

    /// The flow: the standard settings shortcut opens the pane, and each of the
    /// three conventions relabels the same keycap — `&mt LEFT_GUI A` on the demo
    /// Temper's home row, which no other key on that layer spells.
    ///
    /// The key is selected **before** the pane opens, on purpose: every click after
    /// that belongs to the Settings window, so the test never has to bring a window
    /// forward between assertions and cannot accidentally click through to the editor
    /// behind it.
    @MainActor
    func testSwitchingTheModifierConventionRelabelsTheKeycapLive() throws {
        let app = XCUIApplication.demo("temper")
        let key = app.buttons["keymap.key.10"]
        XCTAssertTrue(waitUntilExists(app.buttons["keymap.key.0"], timeout: 30), "the canvas drew")
        XCTAssertTrue(waitUntilExists(key))

        // Criterion 2: the default is macOS glyphs, on a fresh launch with no
        // settings action at all — on the keycap and in the sentence beside it.
        XCTAssertTrue(
            waitUntil(timeout: 10) { binding(key) == "A, MT ⌘, Mod Tap" },
            "a first run draws ⌘ in the keycap's spoken binding, got \(binding(key))"
        )
        key.click()
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["keymap.selection.phrase"], is: "Mod Tap: Hold = ⌘, Tap = A"),
            "the sentence beside the keycap reads the same convention"
        )

        // Criterion 1: the standard menu item's shortcut opens the scene.
        app.typeKey(",", modifierFlags: .command)
        let paneRows = app.radioButtons
        XCTAssertTrue(
            waitUntilExists(paneRows.firstMatch, timeout: 10),
            "⌘, opened the Settings scene with its modifier-display rows"
        )

        // Criterion 7: one pane, one preference. The only choices are the three
        // conventions themselves — no other preference joined them.
        XCTAssertEqual(
            paneRows.count, 3,
            "the pane offers exactly the three modifier conventions"
        )
        for title in conventionTitles {
            XCTAssertTrue(app.radioButtons[title].exists, "the pane offers \(title)")
        }
        XCTAssertEqual(app.checkBoxes.count, 0, "no other preference was added to Settings")
        XCTAssertEqual(app.sliders.count, 0, "no other preference was added to Settings")

        // macOS → Text: criterion 4, v1's literal spellings, live on the canvas and
        // in the sentence behind the pane.
        app.radioButtons["Text"].click()
        XCTAssertTrue(
            waitUntil(timeout: 10) { binding(key) == "A, MT LGUI, Mod Tap" },
            "Text restores the literal spelling, got \(binding(key))"
        )
        XCTAssertTrue(
            waitUntilValue(
                app.staticTexts["keymap.selection.phrase"],
                is: "Mod Tap: Hold = Left GUI, Tap = A"
            ),
            "the sentence follows the pane too, got \(string(app.staticTexts["keymap.selection.phrase"]))"
        )

        // Text → Icons (Windows): criterion 3, ⊞ for the GUI key, across both
        // surfaces.
        app.radioButtons["Icons (Windows)"].click()
        XCTAssertTrue(
            waitUntil(timeout: 10) { binding(key) == "A, MT ⊞, Mod Tap" },
            "Icons (Windows) draws ⊞, got \(binding(key))"
        )
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["keymap.selection.phrase"], is: "Mod Tap: Hold = ⊞, Tap = A"),
            "the sentence reads Windows too"
        )

        // And back to the default, so the pane's own choice is round-trippable.
        app.radioButtons["Icons (macOS)"].click()
        XCTAssertTrue(
            waitUntil(timeout: 10) { binding(key) == "A, MT ⌘, Mod Tap" },
            "Icons (macOS) draws ⌘ again, got \(binding(key))"
        )
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["keymap.selection.phrase"], is: "Mod Tap: Hold = ⌘, Tap = A")
        )
    }

    /// A static text's string on macOS: SwiftUI publishes a `Text`'s string as the
    /// element's accessibility *value*, not its label.
    private func string(_ element: XCUIElement) -> String {
        (element.value as? String) ?? element.label
    }
}
