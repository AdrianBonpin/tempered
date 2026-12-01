import Foundation

/// The one launch argument a UI test may use, and nothing else.
///
/// `Tempered.app --ui-test-demo <persona-id>` asks the app to open Demo Mode
/// against that persona on launch instead of showing the connect screen. It
/// exists for exactly one reason: the XCUITest suite (ticket 23) launches the
/// app once per test method, and every test that only cares about the *editor*
/// was paying for the connect screen's render, its element query and the click
/// that starts Demo Mode. Those seconds are per test, so they are worth more
/// than any single assertion.
///
/// It is a **UI test affordance and nothing more**:
///
/// - Inert without the argument. `demoOption()` returns `nil` for every ordinary
///   launch — Finder, `open`, a developer running the app — so the connect screen
///   is the first screen, as it always was. `ConnectViewUITests`-style coverage
///   of the connect screen launches the app with no arguments, which is the
///   proof.
/// - Not a second connect path. It calls the same `EditorSession.startDemo` the
///   connect screen's button calls, so a test that boots this way runs the real
///   handshake and the real Capability Probe; there is no test-only device.
/// - Not a back door for the app itself. Nothing in the UI reads it, no
///   preference persists it, and an unknown persona id is ignored rather than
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
}
