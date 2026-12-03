import XCTest

/// Flow 10: the **first-run onboarding**, driven end to end.
///
/// This is the suite's one launch that may not use `--ui-test-demo`, because the flow is
/// what covers the connect screen on a first run. It launches with `--ui-test-onboarding`,
/// which gives the run a cleared store of its own (`OnboardingModel`), so completing the
/// flow here never records that on the Mac running the test — and a previous run can never
/// leave the sheet already finished.
///
/// The test drives Welcome → Continue → the Input Monitoring step → Skip, and then proves
/// the connect screen is behind the sheet and reachable. It deliberately does **not** press
/// Grant or Open System Settings: granting needs a person at a real consent prompt, and the
/// action each state offers is pinned over all three states in `OnboardingTests`.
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

        // Welcome → Continue → the one permission, with its live state.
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
        XCTAssertTrue(
            ["Granted", "Not granted", "Not yet asked"].contains(string(status)),
            "the pill should name the live state, got \"\(string(status))\""
        )

        // Skip ends the flow from the permission step, and the connect screen is behind it.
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
