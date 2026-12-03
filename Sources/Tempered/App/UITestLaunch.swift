import Foundation

/// The launch arguments a UI test may use, and nothing else: each affordance is inert
/// unless the suite asked for it by name.
///
/// `Tempered.app --ui-test-demo <persona-id>` asks the app to open Demo Mode
/// against that persona on launch instead of showing the connect screen. It
/// exists for exactly one reason: the XCUITest suite (ticket 23) launches the
/// app once per test method, and every test that only cares about the *editor*
/// was paying for the connect screen's render, its element query and the click
/// that starts Demo Mode. Those seconds are per test, so they are worth more
/// than any single assertion.
///
/// `Tempered.app --ui-test-demo <persona-id> --ui-test-document-directory <path>`
/// additionally points Export and Import at a directory instead of a native
/// panel, because an `NSSavePanel` cannot be driven from XCUITest at all (see
/// `documentDirectoryArgument`). The second argument is read only when the first
/// was honoured, so it cannot redirect a real session.
///
/// They are **UI test affordances and nothing more**:
///
/// - Inert without the argument. `demoOption()` returns `nil` for every ordinary
///   launch — Finder, `open`, a developer running the app — so the connect screen
///   is the first screen, as it always was. `ConnectViewUITests`-style coverage
///   of the connect screen launches the app with no arguments, which is the
///   proof.
/// - Not a second connect path. It calls the same `EditorSession.startDemo` the
///   connect screen's button calls, so a test that boots this way runs the real
///   handshake and the real Capability Probe; there is no test-only device.
/// - Not a back door for the app itself. Nothing in the UI reads them, no
///   preference persists them, and an unknown persona id is ignored rather than
///   guessed at — the connect screen is what you get if the argument is wrong.
///
/// The persona ids are the ones the connect screen shows
/// (`DemoDeviceOption.all`): `temper`, `locked-temper`, `stock-zmk`. They are
/// spelled as strings here so this type does not have to know the personas, and
/// they are resolved through `DemoDeviceOption.all` so an id that no longer
/// exists cannot silently become "the default persona".
enum UITestLaunch {
    /// The argument that asks for a direct start in Demo Mode.
    static let demoArgument = "--ui-test-demo"

    /// The persona id following `demoArgument`, or `nil` when the argument is
    /// absent — which is every launch that is not a UI test.
    ///
    /// A missing or unrecognised id yields `nil` too, so a mistyped test
    /// argument shows the connect screen (and the test fails on its own wait)
    /// rather than quietly running a different persona.
    static func demoPersonaID(arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        guard let flag = arguments.firstIndex(of: demoArgument) else { return nil }
        let value = arguments.index(after: flag)
        guard value < arguments.endIndex else { return nil }
        return arguments[value]
    }

    /// The Demo Mode option to start on launch, or `nil` for an ordinary launch.
    static func demoOption(arguments: [String] = ProcessInfo.processInfo.arguments) -> DemoDeviceOption? {
        guard let id = demoPersonaID(arguments: arguments) else { return nil }
        return DemoDeviceOption.all.first { $0.id == id }
    }

    /// The argument that asks Export and Import to use a directory instead of a
    /// native panel: `--ui-test-document-directory <path>`.
    ///
    /// An `NSSavePanel` cannot be driven from XCUITest — since macOS 10.15 its UI is
    /// drawn by an out-of-process service, so a click on its Save button is not a click
    /// this process can make, and a test that opened one would hang the machine-wide
    /// test lock waiting for a person. The rail's two verbs were therefore only
    /// asserted to be *on screen* (`RightRailUITests`), and the round trip was proven
    /// below them (`KeymapArchiveImportTests`). This argument closes the last gap
    /// honestly: the rail's own Export and Import run, over the real
    /// `KeymapArchiveTransfer` and the real Synthetic Device, and only the panel — the
    /// few centimetres that pick a file — is replaced.
    ///
    /// It is the same kind of affordance as `demoArgument`, and it is inert the same
    /// way: `KeymapArchiveFiles.resolved` ignores it unless the launch *also* asked for
    /// Demo Mode, so no ordinary launch — and no real session — can be pointed at a
    /// directory. `UITestLaunchTests` pins both halves of that.
    static let documentDirectoryArgument = "--ui-test-document-directory"

    /// The directory following `documentDirectoryArgument`, or `nil` when the argument
    /// is absent, malformed, or names nothing.
    ///
    /// A parser and nothing more: whether a directory is *used* is
    /// `KeymapArchiveFiles.resolved`'s decision, and that one also demands Demo Mode.
    static func documentDirectory(arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        value(after: documentDirectoryArgument, arguments: arguments)
    }

    /// The argument that points the **Profiles store** at a directory instead of the
    /// app's own Application Support folder: `--ui-test-profile-directory <path>`.
    ///
    /// The same affordance, for the same reason, as `documentDirectoryArgument`: a UI test
    /// that saves a profile must not write into the store of whoever is using the Mac, and
    /// a test that asserts the empty state cannot run against a store some earlier run
    /// filled. It is inert the same way — `ProfileStore.app` honours it only for a launch
    /// that also asked for Demo Mode, so no ordinary launch can be redirected.
    static let profileDirectoryArgument = "--ui-test-profile-directory"

    /// The directory following `profileDirectoryArgument`, or `nil` when the argument is
    /// absent, malformed, or names nothing. A parser only: `ProfileStore.app` decides.
    static func profileDirectory(arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        value(after: profileDirectoryArgument, arguments: arguments)
    }

    /// The non-empty argument value following `flag`, or `nil`.
    private static func value(after flag: String, arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag) else { return nil }
        let next = arguments.index(after: index)
        guard next < arguments.endIndex else { return nil }
        let value = arguments[next]
        return value.isEmpty ? nil : value
    }

    // MARK: - First-run onboarding

    /// The argument that asks for a **first-run launch**: the onboarding flow on screen,
    /// with a store of its own that is cleared as the launch starts.
    ///
    /// It exists because the flow must be drivable by a UI test *without* starting Demo
    /// Mode (`demoArgument` is what suppresses onboarding, and starting a session would
    /// also skip the connect screen the flow lands on). Like the other affordances it is
    /// inert without the argument: an ordinary launch reads the app's own preferences and
    /// decides from them whether this is a first run.
    ///
    /// The store is a separate suite for the reason `TemperedSettings.uiTestSuite` gives:
    /// a test that completes or skips the flow must never record that on the Mac it runs
    /// on, and a test that asserts the first-run flow must not inherit a completion an
    /// earlier run left behind.
    static let onboardingArgument = "--ui-test-onboarding"

    /// Whether this launch asked to see the first-run flow (`--ui-test-onboarding`).
    static func onboardingRequested(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains(onboardingArgument)
    }

    /// The argument that tells the app **not** to show the first-run flow.
    ///
    /// The existing UI suite is not all Demo-Mode launches: the tests that prove the
    /// connect screen launch with no arguments on purpose, which is exactly the launch a
    /// first run is. They must keep landing on that screen, so they pass this flag — the
    /// one thing they need from the first-run state — rather than each one learning to
    /// dismiss a sheet. It changes nothing else about those launches: no session starts,
    /// and the connect screen's own controls are what they always were.
    static let skipOnboardingArgument = "--ui-test-skip-onboarding"

    /// Whether onboarding is suppressed for this launch.
    ///
    /// Suppressed by the Demo Mode flag (a launch that asked for a session is not a first
    /// run) and by the explicit skip flag. The **raw argument** is what counts here, not a
    /// validated persona: a suite with a mistyped persona still must not meet a sheet over
    /// the connect screen it is asserting on. `--ui-test-onboarding` outranks both: it is
    /// the one argument that asks to see the flow, so it can never be the argument that
    /// hides it. Every other launch — Finder, `open`, a developer running the app — is a
    /// first run only if the store says it is, which is the behaviour a person gets.
    static func suppressesOnboarding(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        if onboardingRequested(arguments: arguments) { return false }
        return arguments.contains(demoArgument) || arguments.contains(skipOnboardingArgument)
    }
}
