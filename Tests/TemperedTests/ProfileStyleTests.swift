import AppKit
import XCTest
@testable import Tempered

/// The curated icon and colour sets a Profile may wear (spec open question 4: curated
/// sets drawn from the design tokens, never free-form pickers).
///
/// They are asserted as **data** because that is what they are: a profile stores a
/// name (`"keyboard"`, `"blue"`), so the set is part of the format — and tickets 12
/// and 13 extend it without re-deriving it in a view.
final class ProfileStyleTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The defaults are the design tokens' own, not a new colour and not a new glyph:
    /// a profile saved without a choice looks like the rest of the app.
    func testTheDefaultIconAndColourAreTheDesignTokensOwn() {
        XCTAssertEqual(ProfileIcon.default, .keyboard)
        XCTAssertEqual(ProfileColor.default, .blue)
        XCTAssertEqual(
            ProfileColor.blue.rgb,
            TemperPalette.dark.accent,
            "the default profile colour is the app's accent token, not an invented one"
        )
    }

    /// Curated means a fixed, short list — and every entry has a distinct stored name and
    /// a distinct colour, so two profiles can never be the same swatch.
    func testTheCuratedSetsAreDistinctAndShortEnoughToChooseFrom() {
        XCTAssertEqual(
            Set(ProfileIcon.allCases.map(\.rawValue)).count,
            ProfileIcon.allCases.count,
            "icon names are the stored value, so they must be unique"
        )
        XCTAssertEqual(
            Set(ProfileColor.allCases.map(\.rgb.hex)).count,
            ProfileColor.allCases.count,
            "two colours with one swatch would be one choice, not two"
        )
        XCTAssertGreaterThanOrEqual(ProfileIcon.allCases.count, 6)
        XCTAssertGreaterThanOrEqual(ProfileColor.allCases.count, 6)
        XCTAssertLessThanOrEqual(ProfileColor.allCases.count, 12, "a curated set, not a colour wheel")
    }

    /// Every curated glyph is a real SF Symbol on this macOS: native iconography, no
    /// custom asset, and a typo cannot reach a row.
    func testEveryCuratedIconIsAnSFSymbolThatExists() {
        for icon in ProfileIcon.allCases {
            XCTAssertNotNil(
                NSImage(systemSymbolName: icon.symbolName, accessibilityDescription: nil),
                "\(icon.rawValue) names \(icon.symbolName), which is not an SF Symbol here"
            )
            XCTAssertFalse(icon.title.isEmpty, "an icon with no spoken name is not accessible")
        }
    }

    /// The colours are gridline's curated accent presets — the design language's own set
    /// (`desktop/src/components/ui/AccentPicker.tsx`), not values invented here.
    func testTheCuratedColoursAreTheDesignLanguagesAccentPresets() {
        XCTAssertEqual(
            ProfileColor.allCases.map(\.rgb.hex),
            [
                "#2563EB", "#3B82F6", "#06B6D4", "#22C55E", "#F59E0B",
                "#EF4444", "#EC4899", "#D946EF", "#8B5CF6", "#64748B",
            ]
        )
        for color in ProfileColor.allCases {
            XCTAssertFalse(color.title.isEmpty)
        }
    }

    /// A stored name this build does not know is a profile it cannot draw, so the
    /// decoding is strict — pinned here at the type, and at the envelope in
    /// `ProfileCodingTests`.
    func testAnUnknownStoredNameDoesNotDecode() {
        XCTAssertNil(ProfileIcon(rawValue: "trident"))
        XCTAssertNil(ProfileColor(rawValue: "chartreuse"))
        XCTAssertEqual(ProfileIcon(rawValue: "keyboard"), .keyboard)
        XCTAssertEqual(ProfileColor(rawValue: "blue"), .blue)
    }
}
