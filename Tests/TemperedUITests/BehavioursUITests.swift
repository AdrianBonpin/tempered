import XCTest

/// The Behaviours route in Demo Mode, driven the way the ticket's criteria are
/// written: create a hold-tap through the form the keyboard describes, see it
/// listed, edit it, remove it — and see the sticky-key schema and the
/// 32-position refusal on the way.
///
/// Demo Mode only (AGENTS.md: UI tests target the Synthetic Device, never
/// hardware). Every assertion is on an accessibility identifier attached to an
/// individual element, never to a container: a SwiftUI container's identifier is
/// inherited by its children and would clobber theirs.
///
/// Screenshots are attached with `.keepAlways`, so a reviewer — or the ticket's
/// "check the screenshot yourself" step — can open the result bundle and see the
/// form the test asserted on.
final class BehavioursUITests: XCTestCase {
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

    /// Opens Demo Mode on the Temper persona and the Behaviours route, and waits
    /// for the pool to be read.
    private func openBehaviours(_ app: XCUIApplication) -> XCUIElement {
        let startDemo = app.buttons["connect.demo.start"]
        XCTAssertTrue(startDemo.waitForExistence(timeout: 30))
        startDemo.click()

        XCTAssertTrue(
            app.staticTexts["demo.banner"].waitForExistence(timeout: 30),
            "Demo Mode opens the shell under its banner"
        )
        let behavioursRow = app.staticTexts["route.behaviours.title"]
        XCTAssertTrue(behavioursRow.waitForExistence(timeout: 30), "the Temper opens the Behaviours route")
        behavioursRow.click()

        let poolTotal = app.staticTexts["behaviours.pool.total"]
        XCTAssertTrue(poolTotal.waitForExistence(timeout: 30), "the route reads the pool when it opens")
        return poolTotal
    }

    /// Scrolls the detail pane until `element` is on screen.
    ///
    /// The form is longer than the window, so the Save row genuinely needs
    /// scrolling — the same thing a person does. The pane is found by the element
    /// it contains, because the sidebar is a scroll view too and scrolling it
    /// would move nothing in the form.
    private func scrollTo(_ element: XCUIElement, _ app: XCUIApplication) {
        guard !element.isHittable else { return }
        let pane = app.scrollViews.containing(.staticText, identifier: "behaviours.editor.title").firstMatch
        let scrollView = pane.exists ? pane : app.scrollViews.firstMatch
        for _ in 0..<15 where !element.isHittable {
            scrollView.scroll(byDeltaX: 0, deltaY: -120)
        }
        XCTAssertTrue(element.isHittable, "\(element) should be reachable by scrolling")
    }

    /// Replaces a text field's contents.
    private func replaceText(_ element: XCUIElement, with text: String, _ app: XCUIApplication) {
        element.click()
        app.typeKey("a", modifierFlags: .command)
        element.typeText(text)
    }

    // MARK: - Criteria 1, 3, 4 and 5

    @MainActor
    func testCreatingEditingAndRemovingAHoldTapInDemoMode() throws {
        let app = XCUIApplication()
        app.launch()
        app.activate()

        let poolTotal = openBehaviours(app)

        // Criterion 3: the per-kind split, derived from the reported total.
        XCTAssertEqual(string(poolTotal), "12 runtime-behaviour slots on this keyboard")
        let holdTapAvailability = app.staticTexts["behaviours.availability.hold-tap"]
        XCTAssertTrue(holdTapAvailability.exists)
        XCTAssertEqual(string(holdTapAvailability), "8 of 8 hold-tap slots free")
        let stickyAvailability = app.staticTexts["behaviours.availability.sticky-key"]
        XCTAssertTrue(stickyAvailability.exists)
        XCTAssertEqual(string(stickyAvailability), "4 of 4 sticky-key slots free")
        XCTAssertTrue(app.staticTexts["behaviours.empty"].exists, "a fresh Temper has no runtime behaviours")

        let createHoldTap = app.buttons["behaviours.create.hold-tap"]
        XCTAssertTrue(createHoldTap.exists)
        XCTAssertTrue(createHoldTap.isEnabled, "eight spare hold-taps are offered")
        attachScreenshot("behaviours-route-empty", app)

        // Criterion 1: creating a hold-tap renders the keyboard's schema.
        createHoldTap.click()

        let title = app.staticTexts["behaviours.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20), "creating claims a slot and opens its form")
        XCTAssertEqual(string(title), "New hold-tap")
        XCTAssertTrue(
            app.staticTexts["behaviours.editor.schema"].exists,
            "the form says where its shape came from"
        )

        let tappingTerm = app.textFields["behaviours.field.tapping_term_ms"]
        XCTAssertTrue(tappingTerm.waitForExistence(timeout: 10))
        XCTAssertEqual(string(tappingTerm), "200", "the pool node's tapping term")
        let quickTap = app.textFields["behaviours.field.quick_tap_ms"]
        XCTAssertTrue(quickTap.exists)
        XCTAssertEqual(string(quickTap), "0")

        // The −1 floor, visible: the hint carries the driver's own bound.
        let priorIdle = app.textFields["behaviours.field.require_prior_idle_ms"]
        XCTAssertTrue(priorIdle.exists)
        XCTAssertEqual(string(priorIdle), "0")
        let priorIdleHint = app.staticTexts["behaviours.field.require_prior_idle_ms.hint"]
        XCTAssertTrue(priorIdleHint.exists, "the schema's range is shown, not implied")
        XCTAssertEqual(
            string(priorIdleHint),
            "Range -1…5000",
            "prior idle's floor is −1 (disabled), so the form must not show 0 as the minimum"
        )

        // Flavor and both boolean switches.
        let flavor = app.popUpButtons["behaviours.field.flavor"]
        XCTAssertTrue(flavor.exists, "flavor renders as a picker of the reported options")
        XCTAssertEqual(string(flavor), "balanced", "the pool node's default")
        for key in ["hold_trigger_on_release", "retro_tap"] {
            let toggle = app.descendants(matching: .any)["behaviours.field.\(key)"].firstMatch
            XCTAssertTrue(toggle.exists, "\(key) renders as a switch")
        }
        let positions = app.textFields["behaviours.field.hold_trigger_key_positions"]
        XCTAssertTrue(positions.exists)
        let positionsHint = app.staticTexts["behaviours.field.hold_trigger_key_positions.hint"]
        XCTAssertEqual(string(positionsHint), "Up to 32 key positions, comma separated")

        // Criterion 4: sub-bindings, read-only, with the explanation.
        XCTAssertTrue(app.staticTexts["behaviours.editor.subbindings.badge"].exists)
        XCTAssertEqual(string(app.staticTexts["behaviours.editor.subbindings.cell.1"]), "Cell 1 — Key (a HID usage, up to 0xE7 or 0x29C)")
        XCTAssertTrue(app.staticTexts["behaviours.editor.subbindings.cell.2"].exists)
        let subBindingNote = app.staticTexts["behaviours.editor.subbindings.note"]
        XCTAssertTrue(subBindingNote.exists)
        XCTAssertTrue(
            string(subBindingNote).contains("no request that edits them here"),
            "the note explains why there is no editor: got \(string(subBindingNote))"
        )
        attachScreenshot("behaviours-hold-tap-form", app)

        // The claim counts against availability while the form is open.
        XCTAssertEqual(
            string(app.staticTexts["behaviours.availability.hold-tap"]),
            "7 of 8 hold-tap slots free"
        )

        // Edit a field and save.
        replaceText(tappingTerm, with: "260", app)
        scrollTo(app.buttons["behaviours.editor.save"], app)
        attachScreenshot("behaviours-hold-tap-form-filled", app)
        app.buttons["behaviours.editor.save"].click()

        let editorGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: title
        )
        wait(for: [editorGone], timeout: 20)

        XCTAssertEqual(string(app.staticTexts["behaviours.row.0.name"]), "Hold-Tap 1")
        XCTAssertEqual(string(app.staticTexts["behaviours.row.0.kind"]), "hold-tap")
        XCTAssertTrue(
            string(app.staticTexts["behaviours.row.0.subbindings"]).contains("2 binding cells"),
            "the row shows the read-only sub-binding summary"
        )
        XCTAssertFalse(app.staticTexts["behaviours.notice"].exists, "no refusal on a valid save")

        // Criterion 5: edit round-trips.
        app.buttons["behaviours.row.0.edit"].click()
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(string(title), "Editing Hold-Tap 1")
        let reopened = app.textFields["behaviours.field.tapping_term_ms"]
        XCTAssertTrue(reopened.waitForExistence(timeout: 10))
        XCTAssertEqual(string(reopened), "260", "the saved value came back from the keyboard")

        replaceText(reopened, with: "300", app)
        scrollTo(app.buttons["behaviours.editor.save"], app)
        app.buttons["behaviours.editor.save"].click()
        wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: title
        )], timeout: 20)

        app.buttons["behaviours.row.0.edit"].click()
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(
            string(app.textFields["behaviours.field.tapping_term_ms"]),
            "300",
            "the second edit round-tripped too"
        )
        scrollTo(app.buttons["behaviours.editor.cancel"], app)
        app.buttons["behaviours.editor.cancel"].click()
        wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: title
        )], timeout: 20)

        // Criterion 5: remove round-trips.
        app.buttons["behaviours.row.0.remove"].click()

        let empty = app.staticTexts["behaviours.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 20), "removing the last behaviour leaves the pool spare")
        XCTAssertEqual(
            string(app.staticTexts["behaviours.availability.hold-tap"]),
            "8 of 8 hold-tap slots free",
            "the freed slot is available again"
        )
        attachScreenshot("behaviours-route-after-remove", app)
    }

    // MARK: - Criterion 2

    @MainActor
    func testCreatingAStickyKeyRendersItsSchemaFields() throws {
        let app = XCUIApplication()
        app.launch()
        app.activate()
        _ = openBehaviours(app)

        app.buttons["behaviours.create.sticky-key"].click()

        let title = app.staticTexts["behaviours.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        XCTAssertEqual(string(title), "New sticky-key")

        let releaseAfter = app.textFields["behaviours.field.release_after_ms"]
        XCTAssertTrue(releaseAfter.waitForExistence(timeout: 10))
        XCTAssertEqual(string(releaseAfter), "1000", "the pool node's release-after")
        XCTAssertEqual(
            string(app.staticTexts["behaviours.field.release_after_ms.hint"]),
            "Range 0…5000"
        )
        for key in ["quick_release", "lazy", "ignore_modifiers"] {
            let toggle = app.descendants(matching: .any)["behaviours.field.\(key)"].firstMatch
            XCTAssertTrue(toggle.exists, "\(key) renders as a switch from the reported schema")
        }

        // A sticky key takes one binding cell, not two.
        XCTAssertTrue(app.staticTexts["behaviours.editor.subbindings.cell.1"].exists)
        XCTAssertFalse(app.staticTexts["behaviours.editor.subbindings.cell.2"].exists)
        attachScreenshot("behaviours-sticky-key-form", app)

        // Cancelling a new form frees the slot it claimed.
        scrollTo(app.buttons["behaviours.editor.cancel"], app)
        app.buttons["behaviours.editor.cancel"].click()
        let empty = app.staticTexts["behaviours.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 20), "the claimed slot went back to being spare")
        XCTAssertEqual(
            string(app.staticTexts["behaviours.availability.sticky-key"]),
            "4 of 4 sticky-key slots free"
        )
    }

    // MARK: - Criterion 6

    @MainActor
    func testMoreThanThirtyTwoKeyPositionsIsRefusedBeforeSaving() throws {
        let app = XCUIApplication()
        app.launch()
        app.activate()
        _ = openBehaviours(app)

        app.buttons["behaviours.create.hold-tap"].click()
        let title = app.staticTexts["behaviours.editor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 20))

        let positions = app.textFields["behaviours.field.hold_trigger_key_positions"]
        XCTAssertTrue(positions.waitForExistence(timeout: 10))
        replaceText(positions, with: (0...32).map(String.init).joined(separator: ","), app)

        let issue = app.staticTexts["behaviours.field.hold_trigger_key_positions.issue"]
        XCTAssertTrue(issue.waitForExistence(timeout: 10), "33 positions are refused")
        XCTAssertEqual(
            string(issue),
            "Hold trigger key positions accepts at most 32 key positions; 33 were given."
        )
        XCTAssertTrue(app.staticTexts["behaviours.editor.refusal"].exists)

        scrollTo(app.buttons["behaviours.editor.save"], app)
        XCTAssertFalse(
            app.buttons["behaviours.editor.save"].isEnabled,
            "the refusal happens before anything reaches the wire, so Save is closed"
        )
        attachScreenshot("behaviours-positions-refused", app)

        // Exactly the cap is accepted.
        replaceText(positions, with: (0...31).map(String.init).joined(separator: ","), app)
        let issueGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: issue
        )
        wait(for: [issueGone], timeout: 10)
        XCTAssertTrue(app.buttons["behaviours.editor.save"].isEnabled, "32 positions are inside the cap")

        scrollTo(app.buttons["behaviours.editor.cancel"], app)
        app.buttons["behaviours.editor.cancel"].click()
    }
}
