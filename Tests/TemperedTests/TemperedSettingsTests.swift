import XCTest
@testable import Tempered

/// The Settings pane's storage: one preference, one deliberately-named key, and a
/// choice that is still there on the next launch.
///
/// The relaunch is the point of this file. `UserDefaults` is a process-wide cache
/// in front of one plist domain, so the honest way to prove a preference survives
/// a quit is to write it through one store and read it back through a **second**
/// store built over the same domain — which is exactly what a relaunch does. The
/// throwaway suite keeps that off this Mac's real preferences.
@MainActor
final class TemperedSettingsTests: XCTestCase {
    /// A suite of its own per test, so two of these can never see each other's
    /// writes and none of them touches the app's own preferences.
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "com.adrianbonpin.tempered.tests.\(UUID().uuidString)"
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        suite = nil
        super.tearDown()
    }

    /// A store over the throwaway suite. Built freshly each time on purpose: the
    /// second one is the "relaunch".
    private func store() throws -> UserDefaultsPreferenceStore {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return UserDefaultsPreferenceStore(defaults: defaults)
    }

    // MARK: - The one preference

    /// Nothing stored — a first run — is macOS glyphs, with no settings action
    /// required (acceptance criterion 2).
    func testAPreferenceNobodyHasSetIsTheAppsDefault() {
        let settings = TemperedSettings(store: InMemoryPreferenceStore())

        XCTAssertEqual(settings.modifierDisplay, .macOS)
        XCTAssertEqual(TemperedSettings.modifierDisplayKey, "modifierDisplay", "the persisted key")
    }

    /// The choice is written under the key the app reads, immediately, so there is
    /// nothing to save and nothing a crash can lose.
    func testChoosingAConventionStoresItUnderTheDeliberateKey() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let settings = TemperedSettings(store: try store())

        settings.modifierDisplay = .windows

        XCTAssertEqual(
            defaults.string(forKey: "modifierDisplay"), "windows",
            "the raw value, under the key the app reads back"
        )
        XCTAssertEqual(defaults.object(forKey: "modifierDisplay") as? String, "windows")
    }

    /// **The acceptance criterion**: the choice survives a relaunch. A second
    /// store and a second `TemperedSettings` over the same domain — a fresh
    /// process — read back what the first one wrote.
    func testAChoiceSurvivesARelaunch() throws {
        let first = TemperedSettings(store: try store())
        first.modifierDisplay = .text

        let relaunched = TemperedSettings(store: try store())

        XCTAssertEqual(relaunched.modifierDisplay, .text)
    }

    /// Every convention round-trips, including the default, so "changed it back"
    /// is stored as deliberately as "changed it".
    func testEveryConventionRoundTripsThroughTheStore() throws {
        for convention in ModifierDisplay.allCases {
            TemperedSettings(store: try store()).modifierDisplay = convention
            XCTAssertEqual(TemperedSettings(store: try store()).modifierDisplay, convention)
        }
    }

    /// A stored value this build cannot read — a future convention, a hand-edited
    /// plist — is the app's default, not a blank pane and not a crash. An
    /// unreadable preference is an unset one.
    func testAnUnreadableStoredValueReadsAsTheDefault() {
        let settings = TemperedSettings(store: InMemoryPreferenceStore(["modifierDisplay": "carrier-pigeon"]))

        XCTAssertEqual(settings.modifierDisplay, .macOS)
    }

    /// Writing the same convention again writes nothing new (the pane's picker can
    /// re-send the selected row), and the store keeps its value.
    func testRewritingTheSameConventionChangesNothing() throws {
        let settings = TemperedSettings(store: try store())

        settings.modifierDisplay = .windows
        settings.modifierDisplay = .windows

        XCTAssertEqual(TemperedSettings(store: try store()).modifierDisplay, .windows)
    }

    // MARK: - The pane adds nothing else

    /// v2 adds exactly one preference; the spec is explicit that nothing else
    /// joins it. This is the guard that keeps a second one out of the type that
    /// persists them: the *only* stored state besides the store is the choice.
    ///
    /// It reads the type's own shape rather than a list of names someone has to
    /// remember to update, which is what makes it a guard rather than a comment.
    func testTheSettingsTypeHoldsExactlyOnePreference() {
        // `@Observable` keeps the value behind an underscore-prefixed stored
        // property and the observation machinery beside it, so the names are read
        // as Swift spells them and the machinery is dropped.
        let stored = Mirror(reflecting: TemperedSettings(store: InMemoryPreferenceStore()))
            .children
            .compactMap(\.label)
            .filter { !$0.contains("observation") && $0 != "store" }
            .map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 }

        XCTAssertEqual(stored, ["modifierDisplay"], "no second preference belongs in v2")
    }

    // MARK: - The launch the app actually makes

    /// An ordinary launch reads the app's own preferences, and a UI-test launch
    /// does not: the suite drives the real pane, so it must never change (or
    /// inherit) this Mac's choice.
    func testAUITestLaunchStartsFromItsOwnPreferences() {
        let ordinary = TemperedSettings.forLaunch(arguments: ["Tempered"])
        XCTAssertEqual(ordinary.modifierDisplay, .macOS)
        XCTAssertFalse(
            TemperedSettings.uiTestSuite.isEmpty,
            "the UI-test domain is a real, separate suite"
        )

        // A UI-test launch starts clean even when the test domain holds a choice
        // an interrupted run left behind.
        let defaults = UserDefaults(suiteName: TemperedSettings.uiTestSuite)!
        defaults.set("text", forKey: TemperedSettings.modifierDisplayKey)
        let uiTest = TemperedSettings.forLaunch(arguments: ["Tempered", "--ui-test-demo", "temper"])
        XCTAssertEqual(uiTest.modifierDisplay, .macOS, "a UI test starts from the default")
        XCTAssertEqual(defaults.string(forKey: TemperedSettings.modifierDisplayKey), nil)
    }

    /// The gate is the **validated persona**, not the raw argument — and the failure is the
    /// safe direction.
    ///
    /// `--ui-test-demo` naming a persona this build does not have starts nothing
    /// (`UITestLaunch.demoOption` is `nil`, so the app shows the connect screen). Such a
    /// launch must not be handed the UI test's preferences either, which is proved without
    /// touching this Mac's real ones: a value left in the test domain is still there after a
    /// launch that went the ordinary way, because the ordinary way never clears — or reads —
    /// it.
    func testAnUnrecognisedPersonaIsNotGivenTheUITestPreferences() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: TemperedSettings.uiTestSuite))
        defaults.set("windows", forKey: TemperedSettings.modifierDisplayKey)
        defer { defaults.removePersistentDomain(forName: TemperedSettings.uiTestSuite) }

        for arguments in [
            ["Tempered", "--ui-test-demo", "no-such-persona"],
            ["Tempered", "--ui-test-demo"],
        ] {
            _ = TemperedSettings.forLaunch(arguments: arguments)
            XCTAssertEqual(
                defaults.string(forKey: TemperedSettings.modifierDisplayKey),
                "windows",
                "\(arguments) is not a UI test, so the UI test's domain was neither read nor cleared"
            )
        }

        defaults.removePersistentDomain(forName: TemperedSettings.uiTestSuite)
    }
}
