import AppKit
import XCTest
@testable import Tempered

/// The icon, verified in the product that ships — not in the source tree.
///
/// The unit-test host *is* `Tempered.app` (`TEST_HOST` in project.yml), so
/// `Bundle.main` is the built app and its Info.plist is the one the Dock reads.
/// The icon's slots themselves are checked from the master at gate time by
/// `scripts/icon-codegen.sh --check` (a shell check, because reading the checkout
/// from a test would trip the Documents-folder TCC prompt — see AGENTS.md). What
/// is asserted here is the wiring: the plist names the icon, the compiled
/// resources are present, AppKit resolves it, and About is fed the same picture.
///
/// Tests may read the built product through `Bundle.main` and nothing else.
@MainActor
final class AppIconTests: XCTestCase {
    private var resources: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Resources")
    }

    private func infoValue(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey: key) as? String
    }

    func testInfoPlistNamesTheCompiledAppIcon() {
        XCTAssertEqual(
            infoValue("CFBundleIconName"),
            "AppIcon",
            "actool names the asset-catalog icon here; macOS 11+ resolves the Dock and Finder icon through it"
        )
        XCTAssertEqual(
            infoValue("CFBundleIconFile"),
            "AppIcon",
            "the legacy icon file name is written by actool alongside CFBundleIconName"
        )
    }

    func testTheCompiledIconResourcesAreInTheProduct() throws {
        let icns = resources.appendingPathComponent("AppIcon.icns")
        XCTAssertTrue(try icns.checkResourceIsReachable(), "AppIcon.icns should be compiled into Contents/Resources")

        let car = resources.appendingPathComponent("Assets.car")
        XCTAssertTrue(
            try car.checkResourceIsReachable(),
            "Assets.car should carry the 10 macOS icon slots (scripts/icon-codegen.sh --check pins them)"
        )
    }

    func testAppKitResolvesTheBundledIcon() throws {
        let icon = try XCTUnwrap(
            AppIconView.bundledIcon,
            "NSApp.applicationIconImage / NSImage(named: \"AppIcon\") should resolve the bundle's icon"
        )
        XCTAssertGreaterThan(icon.size.width, 0)
        XCTAssertGreaterThan(icon.size.height, 0)
        XCTAssertFalse(icon.representations.isEmpty, "the icon should have bitmap representations")
    }

    func testAboutPanelShowsTheNameVersionAndTheSameIcon() throws {
        let options = AboutPanel.options()

        XCTAssertEqual(options[.applicationName] as? String, AppInfo.displayName)
        XCTAssertEqual(
            options[.applicationVersion] as? String,
            infoValue("CFBundleShortVersionString"),
            "About must show the marketing version the bundle reports"
        )
        XCTAssertEqual(options[.version] as? String, infoValue("CFBundleVersion"))

        let icon = try XCTUnwrap(options[.applicationIcon] as? NSImage, "About must be handed the app icon")
        XCTAssertEqual(icon.size, AppIconView.bundledIcon?.size, "About and the Dock must show the same picture")
    }

    func testAboutCreditsCarryTheTaglineAndAnyFontSubstitution() {
        let bothInstalled = TemperFontCatalog(interface: .outfit, technical: .spaceMono)
        let credits = AboutPanel.credits(fontCatalog: bothInstalled).string
        XCTAssertTrue(credits.contains(AppInfo.tagline))
        XCTAssertFalse(credits.lowercased().contains("not installed"))

        let neitherInstalled = TemperFontCatalog(interface: .system, technical: .systemMonospaced)
        let substituted = AboutPanel.credits(fontCatalog: neitherInstalled).string
        XCTAssertTrue(substituted.contains("Outfit is not installed"))
    }

    func testAppInfoMatchesTheBuiltProduct() {
        XCTAssertEqual(infoValue("CFBundleIdentifier"), AppInfo.bundleIdentifier)
        XCTAssertEqual(infoValue("CFBundleDisplayName"), AppInfo.displayName)
    }
}
