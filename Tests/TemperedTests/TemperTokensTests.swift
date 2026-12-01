import XCTest
@testable import Tempered

/// The token table, pinned to gridline's raw values.
///
/// These assertions are deliberately literal hex strings: the design language is
/// inherited from gridline (`gridline/desktop/src/index.css`), so a changed value
/// here is a decision to change the app's appearance, not a refactor. The same
/// table is written out in docs/design-tokens.md; if the two disagree, one of
/// them is wrong and this test says which.
final class TemperTokensTests: XCTestCase {
    // MARK: - Colour

    func testDarkPaletteIsGridlinesRootTokenSet() {
        let dark = TemperPalette.dark
        XCTAssertEqual(dark.canvas.hex, "#0A0A0B")
        XCTAssertEqual(dark.surface.hex, "#18181B")
        XCTAssertEqual(dark.surfaceRaised.hex, "#27272A")
        XCTAssertEqual(dark.border.hex, "#27272A")
        XCTAssertEqual(dark.borderHover.hex, "#3F3F46")
        XCTAssertEqual(dark.text.hex, "#FAFAFA")
        XCTAssertEqual(dark.textMuted.hex, "#A1A1AA")
        XCTAssertEqual(dark.accent.hex, "#2563EB")
        XCTAssertEqual(dark.accentHover.hex, "#1D4ED8")
        XCTAssertEqual(dark.accentMuted.hex, "#60A5FA")
    }

    func testLightPaletteIsGridlinesLightOverrideSet() {
        let light = TemperPalette.light
        XCTAssertEqual(light.canvas.hex, "#FAFAFA")
        XCTAssertEqual(light.surface.hex, "#FFFFFF")
        XCTAssertEqual(light.surfaceRaised.hex, "#F4F4F5")
        XCTAssertEqual(light.border.hex, "#E4E4E7")
        XCTAssertEqual(light.borderHover.hex, "#D4D4D8")
        XCTAssertEqual(light.text.hex, "#18181B")
        XCTAssertEqual(light.textMuted.hex, "#71717A")

        // gridline keeps one blue in both appearances: the light set overrides the
        // surfaces and text, never the accent.
        XCTAssertEqual(light.accent.hex, "#2563EB")
        XCTAssertEqual(light.accentHover.hex, "#1D4ED8")
        XCTAssertEqual(light.accentMuted.hex, "#60A5FA")
    }

    func testLightIsACompleteOverrideNotAPartialTint() {
        // Every surface and text token must differ between appearances; a token
        // that stayed dark in light mode is the bug this catches.
        let dark = TemperPalette.dark
        let light = TemperPalette.light
        for role in TemperColorRole.allCases where role != .accent && role != .accentHover && role != .accentMuted {
            XCTAssertNotEqual(dark.rgb(role), light.rgb(role), "\(role) should be overridden in light appearance")
        }
    }

    func testAppearanceSelectsThePalette() {
        XCTAssertEqual(TemperPalette.forAppearance(.dark), .dark)
        XCTAssertEqual(TemperPalette.forAppearance(.light), .light)
    }

    func testRoleLookupReturnsTheMatchingToken() {
        let palette = TemperPalette.dark
        for role in TemperColorRole.allCases {
            XCTAssertEqual(palette.rgb(role), palette.table.first { $0.role == role }?.value)
        }
        XCTAssertEqual(palette.table.count, TemperColorRole.allCases.count)
        XCTAssertEqual(palette.rgb(.canvas), palette.canvas)
        XCTAssertEqual(palette.rgb(.accentMuted), palette.accentMuted)
    }

    func testRGBHexRoundTrips() {
        XCTAssertEqual(TemperRGB(hex: 0x2563EB).hex, "#2563EB")
        XCTAssertEqual(TemperRGB(hex: 0x000000).hex, "#000000")
        XCTAssertEqual(TemperRGB(hex: 0xFFFFFF).hex, "#FFFFFF")
    }

    // MARK: - Shape by role

    func testShapeByRoleUsesTailwindsRadii() {
        // Tailwind 4's defaults, which is what gridline's class names resolve to.
        XCTAssertEqual(TemperShapeRole.input.radius, 8)          // rounded-lg
        XCTAssertEqual(TemperShapeRole.panel.radius, 12)         // rounded-xl
        XCTAssertEqual(TemperShapeRole.glassDialog.radius, 16)   // rounded-2xl
        XCTAssertEqual(TemperShapeRole.pillButton.radius, 9999)  // rounded-full
        XCTAssertEqual(TemperRadius.lg, 8)
        XCTAssertEqual(TemperRadius.xl, 12)
        XCTAssertEqual(TemperRadius.xxl, 16)
        XCTAssertEqual(TemperRadius.md, 6)
    }

    // MARK: - Type scale

    func testTypeScaleIsTinyAndExact() {
        XCTAssertEqual(TemperTypeScale.micro, 10)     // text-[10px]
        XCTAssertEqual(TemperTypeScale.caption, 11)   // text-[11px]
        XCTAssertEqual(TemperTypeScale.small, 12)     // text-xs
        XCTAssertEqual(TemperTypeScale.body, 14)      // text-sm
        XCTAssertEqual(TemperTypeScale.emphasis, 16)  // text-base
        XCTAssertEqual(TemperTypeScale.title, 18)     // text-lg
        XCTAssertEqual(
            TemperTypeScale.title,
            [TemperTypeScale.micro, TemperTypeScale.caption, TemperTypeScale.small,
             TemperTypeScale.body, TemperTypeScale.emphasis, TemperTypeScale.title].max(),
            "18pt is the largest size in the app — gridline has nothing larger in its UI"
        )
    }

    // MARK: - Borders and motion

    func testBorderIsOnePoint() {
        XCTAssertEqual(TemperBorder.width, 1)
    }

    func testMotionIsThe150MillisecondCurve() {
        XCTAssertEqual(TemperMotion.milliseconds, 150)
        XCTAssertEqual(TemperMotion.duration, 0.15)
        XCTAssertEqual(Int(TemperMotion.duration * 1000), TemperMotion.milliseconds)
    }
}
