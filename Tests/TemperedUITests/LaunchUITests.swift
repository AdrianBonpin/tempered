import XCTest

/// Placeholder UI test proving the XCUITest target really runs against the
/// launched app. Ticket 23 grows this into the five critical Demo Mode flows.
///
/// Requires a GUI login session (Aqua); there is no headless substitute for
/// XCUITest on macOS.
final class LaunchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAppLaunchesAndShowsItsWindow() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(
            waitUntilExists(app.windows.firstMatch, timeout: 30),
            "Tempered should open a native window"
        )
        XCTAssertTrue(
            waitUntilExists(app.staticTexts["app.title"], timeout: 10),
            "The window should show the app name"
        )
        XCTAssertTrue(
            app.staticTexts["app.version"].exists,
            "The window should show the app version line"
        )
        XCTAssertTrue(
            app.staticTexts["app.tagline"].exists,
            "The window should show the app tagline"
        )
    }
}
