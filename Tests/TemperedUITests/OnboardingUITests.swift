import XCTest

/// Flow 10: the **first-run onboarding**, driven end to end.
///
/// This is the suite's one launch that may not use `--ui-test-demo`, because the flow is
/// what covers the connect screen on a first run. It launches with `--ui-test-onboarding`,
/// which gives the run a cleared store of its own (`OnboardingModel`), so completing the
/// flow here never records that on the Mac running the test — and a previous run can never
/// leave the sheet already finished.
///
/// The test drives Welcome → Continue → the Input Monitoring step → Continue → the
/// Accessibility step → Continue → the Ready step → Skip, and then proves the connect screen
/// is behind the sheet and reachable. It deliberately does **not** press Grant or Open System
/// Settings on either permission: granting needs a person at a real consent prompt, and the
/// action each state offers is pinned over all three states in `OnboardingTests`.
///
/// The last step is asserted as *content*, not as decoration: the three summary rows report
/// the live state of **both** permissions and the fact that no keyboard is connected, and the
/// three "what next" rows name the things a new person can actually do. The flow's own store
/// is cleared for every `--ui-test-onboarding` launch, which is what keeps this test able to
/// see the flow at all now that the app records the show as it presents it.
///
/// Requires a GUI login session (Aqua), like the rest of the suite.
final class OnboardingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A static text's string on macOS. SwiftUI usually publishes a `Text`'s string as the
    /// element's accessibility *value*; a heading (`accessibilityAddTraits(.isHeader)`)
    /// publishes it as the label, so read a non-empty value first and fall back to the
    /// label rather than asserting on an empty string.
    private func string(_ element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty { return value }
        return element.label
    }

    @MainActor
    func testFirstLaunchDrivesWelcomeThroughThePermissionStepAndSkipToTheConnectScreen() throws {
        let app = XCUIApplication.firstRun()

        // The flow is the first thing a first run shows, over the connect screen.
        let title = app.staticTexts["onboarding.title"]
        XCTAssertTrue(waitUntilExists(title, timeout: 30), "the first-run flow should cover the connect screen")
        XCTAssertEqual(string(title), "Welcome to Tempered")

        let steps = app.descendants(matching: .any)["onboarding.steps"]
        XCTAssertTrue(waitUntilExists(steps, timeout: 10), "the page dots are on the sheet")
        XCTAssertEqual(string(steps), "Step 1 of 4", "the dots announce where the flow is")

        let back = app.buttons["onboarding.back"]
        XCTAssertTrue(back.exists, "Back is on the first step")
        XCTAssertFalse(back.isEnabled, "Back does nothing on the first step")
        XCTAssertTrue(app.buttons["onboarding.continue"].exists)
        XCTAssertTrue(app.buttons["onboarding.skip"].exists, "Skip is visible from the first step")

        // Welcome → Continue → the first permission, with its live state.
        app.buttons["onboarding.continue"].click()
        XCTAssertTrue(
            waitUntil(timeout: 10) { string(app.staticTexts["onboarding.title"]) == "Input Monitoring" },
            "Continue should move to the Input Monitoring step"
        )
        XCTAssertEqual(string(steps), "Step 2 of 4")

        let card = app.descendants(matching: .any)["onboarding.card"]
        XCTAssertTrue(waitUntilExists(card, timeout: 10), "the permission card is on the step")

        // Whatever this Mac's consent state is, the pill speaks it. The test does not press
        // Grant or Open System Settings: a grant needs a person at a real prompt, and every
        // state's action is pinned in `OnboardingTests`.
        let status = app.descendants(matching: .any)["onboarding.status"]
        XCTAssertTrue(waitUntilExists(status, timeout: 10), "the live status pill is on the card")
        let consentStatus = string(status)
        XCTAssertTrue(
            ["Granted", "Not granted", "Not yet asked"].contains(consentStatus),
            "the pill should name the live state, got \"\(consentStatus)\""
        )

        // Continue → the second permission, which is its own step and its own decision.
        app.buttons["onboarding.continue"].click()
        XCTAssertTrue(
            waitUntil(timeout: 10) { string(app.staticTexts["onboarding.title"]) == "Accessibility" },
            "Continue should move to the Accessibility step"
        )
        XCTAssertEqual(string(steps), "Step 3 of 4")
        XCTAssertTrue(waitUntilExists(card, timeout: 10), "the Accessibility card is on its step")
        XCTAssertTrue(
            card.label == "Accessibility",
            "each permission card is named for its own consent, got \"\(card.label)\""
        )
        let accessibilityStatus = string(status)
        XCTAssertTrue(
            ["Granted", "Not granted", "Not yet asked"].contains(accessibilityStatus),
            "the Accessibility pill should name the live state, got \"\(accessibilityStatus)\""
        )

        // Continue → Ready: what is true at that moment, and what a person can do next.
        app.buttons["onboarding.continue"].click()
        XCTAssertTrue(
            waitUntil(timeout: 10) { string(app.staticTexts["onboarding.title"]) == "You're ready" },
            "Continue should move to the Ready step"
        )
        XCTAssertEqual(string(steps), "Step 4 of 4")
        XCTAssertEqual(app.buttons["onboarding.continue"].label, "Done", "the last step's primary action is Done")

        // The summary reads the same live state the two permission steps drew, plus the
        // keyboard.
        let permissionSummary = app.descendants(matching: .any)["onboarding.ready.permission"]
        XCTAssertTrue(waitUntilExists(permissionSummary, timeout: 10), "the Ready step summarises the permission")
        XCTAssertTrue(
            permissionSummary.label.hasPrefix("Input Monitoring"),
            "the summary names the permission, got \"\(permissionSummary.label)\""
        )
        XCTAssertTrue(
            permissionSummary.label.contains(consentStatus),
            "the summary and the pill agree, got \"\(permissionSummary.label)\" and \"\(consentStatus)\""
        )

        // The second permission is reported too, or a person could not tell whether capture
        // is on without reopening the test. Skip is pressed from here, so this is the last
        // look the flow gets.
        let accessibilitySummary = app.descendants(matching: .any)["onboarding.ready.accessibility"]
        XCTAssertTrue(
            waitUntilExists(accessibilitySummary, timeout: 10),
            "the Ready step reports Accessibility as well as Input Monitoring"
        )
        XCTAssertTrue(
            accessibilitySummary.label.hasPrefix("Accessibility"),
            "the second summary row names its own consent, got \"\(accessibilitySummary.label)\""
        )
        XCTAssertTrue(
            accessibilitySummary.label.contains(accessibilityStatus),
            "the summary and the pill agree, got \"\(accessibilitySummary.label)\" and \"\(accessibilityStatus)\""
        )

        let keyboardSummary = app.descendants(matching: .any)["onboarding.ready.keyboard"]
        XCTAssertTrue(keyboardSummary.exists, "the Ready step says whether a keyboard is connected")
        XCTAssertTrue(
            keyboardSummary.label.contains("Not connected yet"),
            "this launch has no session, and the flow says so rather than assuming one, got \"\(keyboardSummary.label)\""
        )

        // What next: the three things a new person can actually do, each its own row.
        let nextRows = ["Edit a keymap", "Explore the editor in Demo Mode", "Open the Keyboard Test"]
        for (index, title) in nextRows.enumerated() {
            let row = app.descendants(matching: .any)["onboarding.ready.next.\(index)"]
            XCTAssertTrue(waitUntilExists(row, timeout: 10), "the Ready step offers \(title)")
            XCTAssertTrue(
                row.label.contains(title),
                "row \(index) should name \"\(title)\"; it reads \"\(row.label)\""
            )
        }

        // The two actions are still the step's ending.
        XCTAssertTrue(app.buttons["onboarding.connect"].exists)
        XCTAssertTrue(app.buttons["onboarding.demo"].exists)

        // Skip ends the flow from the last step, and the connect screen is behind it.
        app.buttons["onboarding.skip"].click()
        XCTAssertTrue(waitUntilGone(title, timeout: 10), "Skip should close the flow")
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["app.title"], timeout: 10),
            "the connect screen should be reachable after the flow"
        )
        XCTAssertTrue(app.staticTexts["app.tagline"].exists)
        XCTAssertTrue(
            waitUntilExists(app.buttons[UITestSupport.demoStart], timeout: 10),
            "the connect screen's own offers are unchanged by the flow"
        )
    }
}
