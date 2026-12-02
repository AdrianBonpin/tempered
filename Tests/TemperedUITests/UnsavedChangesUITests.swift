import XCTest

/// The Unsaved Changes flow in Demo Mode: an edit puts the bar on screen, and Save
/// takes it away.
///
/// One method, because it is one flow. The assertions are on the accessibility tree
/// — the bar's identifier, the subsystem phrase the keyboard's own announcement
/// produced, the Save button, and the bar's disappearance — so what is proven is
/// that the *view* follows what the Synthetic Temper announced, not that a local
/// flag was set. The model's rules (that `save_changes` returning is not the
/// indicator clearing, that the flags are per subsystem) are pinned over a scripted
/// wire in `UnsavedChangesTests`; what only a running app can prove is that the
/// announcement reaches the screen and that Save is offered there.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for
/// XCUITest on macOS.
final class UnsavedChangesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAnEditShowsTheIndicatorAndSaveClearsIt() throws {
        // The app's UI test affordance, not a second connect path: `--ui-test-demo`
        // calls the same `startDemo` the connect screen's button does.
        let app = XCUIApplication.demo("temper")

        XCTAssertTrue(
            waitUntilExists(app.buttons["keymap.key.0"], timeout: 30),
            "the Keymap route should draw the keyboard's keys once the session is live"
        )
        XCTAssertFalse(
            app.staticTexts["unsaved.indicator"].exists,
            "a freshly booted keyboard has nothing unsaved, so there is no bar"
        )

        // One edit, made the way a person makes one: select a key, find a
        // behaviour in the bottom picker, choose it. The write lands on the Synthetic
        // Temper's RAM, which announces the change — and the announcement is what
        // puts the bar on screen.
        app.buttons["keymap.key.0"].click()
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["picker.title"], timeout: 10),
            "selecting a key opens the Behaviour Picker"
        )

        // The search comes **before** the tap, and that order is load-bearing: the
        // panel is a fixed-height scroll view over a `LazyVStack`, so only the rows
        // near the top of the list exist in the accessibility tree. Momentary Layer
        // (`picker.behaviour.3`) sits two rows below the `Layer` heading — past the
        // realised part — so asserting it on the unfiltered list fails every time on
        // every machine, not slowly. Filtering first is what `QuickAssignUITests`
        // does for the same reason, and it leaves the edit exactly as real: the same
        // row, the same click, the same `set_layer_binding` write.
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
        // A SwiftUI `Text` publishes the string through `value`, not `label` — the
        // reason the suite's other read-outs (`keymap.selection`, `picker.current`,
        // `keymap.active-layer`) all assert with `waitUntilValue`. Polling rather
        // than asserting once also matters: the bar and its summary come from the same
        // announcement, but they are two elements, and a snapshot taken between them
        // is not a failure.
        XCTAssertTrue(
            waitUntilValue(app.staticTexts["unsaved.summary"], is: "the keymap", timeout: 10),
            "the bar names the subsystem the keyboard reported"
        )
        XCTAssertTrue(app.buttons["unsaved.save"].exists, "Save is offered whenever changes exist")
        XCTAssertTrue(app.buttons["unsaved.discard"].exists, "and so is Discard")

        // Save writes NVS; the indicator clears on the keyboard's announcement that
        // it did, which is why this waits rather than asserting immediately after
        // the click.
        app.buttons["unsaved.save"].click()

        XCTAssertTrue(
            waitUntilGone(app.staticTexts["unsaved.indicator"], timeout: 15),
            "the bar goes away when the keyboard announces the changes are stored"
        )
        XCTAssertFalse(app.buttons["unsaved.save"].exists, "and its controls go with it")
    }
}
