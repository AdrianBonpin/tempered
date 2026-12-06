import XCTest
@testable import Tempered

/// Keeps the identity declared in `AppInfo` and the identity baked into the
/// built product from drifting apart, and pins the `versionLine` format.
final class AppInfoTests: XCTestCase {
    func testBuiltProductCarriesTheDeclaredBundleIdentifier() {
        // The test host is Tempered.app, so this reads the app's own Info.plist.
        XCTAssertEqual(Bundle.main.bundleIdentifier, AppInfo.bundleIdentifier)
    }

    func testBuiltProductIsDisplayedAsTempered() {
        let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        XCTAssertEqual(displayName, AppInfo.displayName)
    }

    func testBuiltProductReportsAVersionLine() {
        XCTAssertEqual(
            AppInfo.versionLine(),
            AppInfo.versionLine(
                version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            )
        )
        XCTAssertTrue(
            AppInfo.versionLine().hasPrefix("Tempered "),
            "versionLine() should start with the display name, got \(AppInfo.versionLine())"
        )
    }

    func testVersionLineNamesAppVersionAndBuild() {
        XCTAssertEqual(AppInfo.versionLine(version: "1.2.3", build: "45"), "Tempered 1.2.3 (45)")
    }

    func testVersionLineDegradesWhenVersionKeysAreMissing() {
        XCTAssertEqual(AppInfo.versionLine(version: nil, build: nil), "Tempered")
        XCTAssertEqual(AppInfo.versionLine(version: "1.2.3", build: nil), "Tempered 1.2.3")
        XCTAssertEqual(AppInfo.versionLine(version: nil, build: "45"), "Tempered (45)")
    }

    /// The support link is data, so it is asserted here rather than by opening a menu:
    /// one address, over TLS, on the project's own Ko-fi page. A link that drifted to
    /// `http`, to another host, or to someone else's page would be a silent redirect of
    /// a person's goodwill, and this test is what stops it.
    func testTheSupportLinkIsTheProjectsKoFiPageOverTLS() {
        let url = AppInfo.supportURL
        XCTAssertNotNil(url, "AppInfo.supportURLString should parse as a URL")
        XCTAssertEqual(url?.scheme, "https")
        XCTAssertEqual(url?.host, "ko-fi.com")
        XCTAssertEqual(url?.path, "/adrianbonpin")
    }
}
