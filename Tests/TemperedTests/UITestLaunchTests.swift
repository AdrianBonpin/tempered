import XCTest
@testable import Tempered

/// Pins the two launch arguments the UI suite uses, and — more importantly — that
/// they are inert without them.
///
/// The arguments are UI test affordances (`UITestLaunch`), so the property worth
/// testing is not "it works" but "nothing happens without it": an ordinary launch
/// must still be the connect screen first, which is what
/// `AppShellUITests.testFirstLaunchShowsTheConnectScreenWithDemoModeAndTransportSections`
/// asserts against the running app — and must still Export and Import through the
/// native panels, which is what the last section here pins.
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
        // The ids are the connect screen's own: the demo card's picker tags its
        // rows with them (`DemoCard.pickerIdentifier`). Pinned here so a renamed
        // persona breaks a unit test rather than a slow UI run.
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

    // MARK: - The document-directory affordance

    /// The argument the round-trip UI test passes (`DocumentRoundTripUITests`), so the
    /// panel can be replaced by a directory. Its two properties are the ones every
    /// affordance in this file needs: it does nothing unless it is asked for, and it
    /// cannot be reached from a launch that did not also ask for Demo Mode.

    private let directoryFlag = UITestLaunch.documentDirectoryArgument

    func testAnOrdinaryLaunchNamesNoDocumentDirectory() {
        XCTAssertNil(UITestLaunch.documentDirectory(arguments: []))
        XCTAssertNil(UITestLaunch.documentDirectory(arguments: ["/path/to/Tempered.app/Contents/MacOS/Tempered"]))
        XCTAssertNil(
            UITestLaunch.documentDirectory(arguments: ["--uitest-document-directory", "/tmp/x"]),
            "the flag is spelled exactly"
        )
    }

    func testTheDirectoryFlagWithoutADirectoryNamesNothing() {
        XCTAssertNil(UITestLaunch.documentDirectory(arguments: [directoryFlag]))
        XCTAssertNil(UITestLaunch.documentDirectory(arguments: [directoryFlag, ""]), "an empty path is not a path")
    }

    func testTheDirectoryIsReadFromItsPositionNotAnywhereInTheArguments() {
        XCTAssertEqual(
            UITestLaunch.documentDirectory(arguments: ["-SomeArg", directoryFlag, "/tmp/documents", "-x", "y"]),
            "/tmp/documents"
        )
    }

    /// The inertness that matters: an ordinary launch keeps the native panels, which is
    /// the only thing a person ever sees. `ArchiveFilePanels` is the real one, so this
    /// asserts identity of the type the rail would use.
    @MainActor
    func testAnOrdinaryLaunchUsesTheNativePanels() {
        XCTAssertTrue(KeymapArchiveFiles.resolved(arguments: []) is ArchiveFilePanels)
        XCTAssertTrue(
            KeymapArchiveFiles.resolved(arguments: ["-NSDocumentRevisionsDebugMode", "YES"]) is ArchiveFilePanels
        )
    }

    /// Half an argument is not enough. A directory on its own — a stray flag in a
    /// shell alias, a developer's experiment — must not point a real session's Export
    /// at a folder.
    @MainActor
    func testTheDocumentDirectoryAloneDoesNotRedirectTheRail() {
        XCTAssertTrue(
            KeymapArchiveFiles.resolved(arguments: [directoryFlag, "/tmp/documents"]) is ArchiveFilePanels,
            "the directory only applies to a launch that also asked for Demo Mode"
        )
        XCTAssertTrue(
            KeymapArchiveFiles.resolved(arguments: [demoFlag, "no-such-persona", directoryFlag, "/tmp/documents"]) is ArchiveFilePanels,
            "a persona the app does not have is not Demo Mode, so the rail keeps its panels"
        )
    }

    /// Both halves, and the path is the one the launch named — not a default the app
    /// invented.
    @MainActor
    func testBothArgumentsTogetherPointTheRailAtThatDirectory() {
        let resolved = KeymapArchiveFiles.resolved(
            arguments: [demoFlag, DemoDeviceOption.temper.id, directoryFlag, "/tmp/documents"]
        )

        guard let files = resolved as? UITestDocumentFiles else {
            return XCTFail("a launch asking for both should use the directory, got \(type(of: resolved))")
        }
        XCTAssertEqual(files.directory.path, "/tmp/documents")
    }

    // MARK: - The profile-directory affordance

    /// The argument `ProfilesUITests` passes, so a run that saves a profile writes it to a
    /// directory the run names instead of the store of whoever is using the Mac. Same two
    /// properties as the document one: it does nothing unless asked for, and it is read from
    /// its own position rather than guessed at.

    private let profileDirectoryFlag = UITestLaunch.profileDirectoryArgument

    func testAnOrdinaryLaunchNamesNoProfileDirectory() {
        XCTAssertNil(UITestLaunch.profileDirectory(arguments: []))
        XCTAssertNil(UITestLaunch.profileDirectory(arguments: ["/path/to/Tempered.app/Contents/MacOS/Tempered"]))
        XCTAssertNil(
            UITestLaunch.profileDirectory(arguments: ["--uitest-profile-directory", "/tmp/x"]),
            "the flag is spelled exactly"
        )
        XCTAssertNil(UITestLaunch.profileDirectory(arguments: [profileDirectoryFlag]))
        XCTAssertNil(UITestLaunch.profileDirectory(arguments: [profileDirectoryFlag, ""]), "an empty path is not a path")
        XCTAssertEqual(
            UITestLaunch.profileDirectory(arguments: ["-SomeArg", profileDirectoryFlag, "/tmp/profiles", "-x"]),
            "/tmp/profiles"
        )
    }

    /// The affordance is inert without Demo Mode: a stray flag in a shell alias cannot point
    /// a real session's store at a folder (`ProfileStoreTests` asserts the store's side of
    /// it, because resolving the app's own location needs the app target).
    func testTheProfileDirectoryFlagIsNotAnOrdinaryLaunchArgument() {
        XCTAssertNil(UITestLaunch.demoOption(arguments: [profileDirectoryFlag, "/tmp/profiles"]))
    }

    // MARK: - The first-run onboarding affordances

    /// An ordinary launch asks for neither: no `--ui-test-demo`, no skip flag and no
    /// first-run request, so the flow's own persisted state decides whether it appears.
    func testAnOrdinaryLaunchSuppressesNothingAndRequestsNoFirstRun() {
        XCTAssertFalse(UITestLaunch.onboardingRequested(arguments: []))
        XCTAssertFalse(UITestLaunch.onboardingRequested(arguments: ["/path/to/Tempered.app/Contents/MacOS/Tempered"]))
        XCTAssertFalse(UITestLaunch.suppressesOnboarding(arguments: []))
    }

    /// The three ways a UI test says what it wants from the first run: a Demo Mode launch
    /// is not a first run, the explicit skip flag hides the flow without starting a
    /// session, and `--ui-test-onboarding` asks for it — and outranks both, so it can never
    /// be the argument that hides what it asked to see.
    func testTheFirstRunFlagsSayWhatTheLaunchWants() {
        let skip = UITestLaunch.skipOnboardingArgument
        let requested = UITestLaunch.onboardingArgument

        XCTAssertTrue(UITestLaunch.suppressesOnboarding(arguments: [skip]))
        XCTAssertTrue(UITestLaunch.suppressesOnboarding(arguments: [demoFlag, DemoDeviceOption.temper.id]))
        XCTAssertTrue(
            UITestLaunch.suppressesOnboarding(arguments: [demoFlag, "no-such-persona"]),
            "an unknown persona is still a launch that asked for Demo Mode"
        )

        XCTAssertTrue(UITestLaunch.onboardingRequested(arguments: [requested]))
        XCTAssertFalse(UITestLaunch.suppressesOnboarding(arguments: [requested]))
        XCTAssertFalse(
            UITestLaunch.suppressesOnboarding(arguments: [requested, skip]),
            "the request to see the flow outranks the flag that would hide it"
        )
    }
}
