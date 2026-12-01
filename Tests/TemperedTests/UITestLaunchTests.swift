import XCTest
@testable import Tempered

/// Pins the one launch argument the UI suite uses, and — more importantly — that
/// it is inert without it.
///
/// The argument is a UI test affordance (`UITestLaunch`), so the property worth
/// testing is not "it works" but "nothing happens without it": an ordinary launch
/// must still be the connect screen first, which is what
/// `AppShellUITests.testFirstLaunchShowsTheConnectScreenWithDemoModeAndTransportSections`
/// asserts against the running app.
final class UITestLaunchTests: XCTestCase {
    private let demoFlag = UITestLaunch.demoArgument

    func testAnOrdinaryLaunchAsksForNoDemoMode() {
        XCTAssertNil(UITestLaunch.demoPersonaID(arguments: []))
        XCTAssertNil(UITestLaunch.demoOption(arguments: []))
    }

    func testArgumentsThatAreNotTheFlagAskForNoDemoMode() {
        // Real launches carry plenty of arguments — macOS appends its own — and
        // none of them may start a session.
        XCTAssertNil(UITestLaunch.demoOption(arguments: ["/path/to/Tempered.app/Contents/MacOS/Tempered"]))
        XCTAssertNil(UITestLaunch.demoOption(arguments: ["-NSDocumentRevisionsDebugMode", "YES"]))
        XCTAssertNil(UITestLaunch.demoOption(arguments: ["--uitest-demo", "temper"]), "the flag is spelled exactly")
    }

    func testTheFlagAloneAsksForNoDemoMode() {
        XCTAssertNil(UITestLaunch.demoPersonaID(arguments: [demoFlag]))
        XCTAssertNil(UITestLaunch.demoOption(arguments: [demoFlag]), "a flag with no persona names nothing to boot")
    }

    func testAnUnknownPersonaIsIgnoredRatherThanGuessed() {
        XCTAssertEqual(UITestLaunch.demoPersonaID(arguments: [demoFlag, "no-such-persona"]), "no-such-persona")
        XCTAssertNil(
            UITestLaunch.demoOption(arguments: [demoFlag, "no-such-persona"]),
            "an id that is not a persona must show the connect screen, not the default persona"
        )
    }

    func testEachConnectScreenPersonaCanBeAskedFor() {
        // The ids are the connect screen's own: `connect.persona.<id>`. Pinned
        // here so a renamed persona breaks a unit test rather than a slow UI run.
        for option in DemoDeviceOption.all {
            XCTAssertEqual(
                UITestLaunch.demoOption(arguments: [demoFlag, option.id]),
                option,
                "\(demoFlag) \(option.id) should boot the \(option.title) persona"
            )
        }
    }

    func testTheFlagIsReadFromItsPositionNotAnywhereInTheArguments() {
        // A trailing argument list must not shift the read: whatever follows the
        // flag is the persona, and nothing else is.
        let option = DemoDeviceOption.lockedTemper
        XCTAssertEqual(
            UITestLaunch.demoOption(arguments: ["-SomeArg", demoFlag, option.id, "-AnotherArg", "x"]),
            option
        )
    }
}
