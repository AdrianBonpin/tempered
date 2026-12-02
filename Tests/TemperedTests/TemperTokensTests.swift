import XCTest
@testable import Tempered

/// The token table, pinned to gridline's raw values.
///
/// These assertions are deliberately literal hex strings: the design language is
/// inherited from gridline (`gridline/desktop/src/index.css`), so a changed value
/// here is a decision to change the app's appearance, not a refactor. The same
/// table is written out in docs/design-tokens.md; if the two disagree, one of
/// them is wrong and this test says which. Two light values diverge from
/// gridline on purpose — they failed WCAG AA as inherited — and the last section
/// here computes every text and component-boundary pair so that a palette change
/// cannot quietly reintroduce one.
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
        // Tempered's own token, not gridline's: the label drawn on an accent fill.
        XCTAssertEqual(dark.onAccent.hex, "#FAFAFA")
    }

    func testLightPaletteIsGridlinesLightOverrideSet() {
        let light = TemperPalette.light
        XCTAssertEqual(light.canvas.hex, "#FAFAFA")
        XCTAssertEqual(light.surface.hex, "#FFFFFF")
        XCTAssertEqual(light.surfaceRaised.hex, "#F4F4F5")
        XCTAssertEqual(light.border.hex, "#E4E4E7")
        XCTAssertEqual(light.borderHover.hex, "#D4D4D8")
        XCTAssertEqual(light.text.hex, "#18181B")

        // Two values DIVERGE from gridline's `:root.light`, which has #71717A here
        // and #60A5FA below: both fail WCAG AA (4.5:1) for the 10–12 pt scale on
        // light surfaces (4.40:1 on `surfaceRaised`, and 2.44/2.54/2.31:1). The
        // replacements are the next step of the same zinc ramp and the palette's
        // own accent, and they are measured in
        // `testEveryTextPairClearsWCAGAAOnEverySurface` below.
        XCTAssertEqual(light.textMuted.hex, "#52525B")

        // The accent is unchanged: one blue, both appearances. That is what makes
        // the light `accentMuted` equal to the light `accent` — deliberately, and
        // measured, not an oversight.
        XCTAssertEqual(light.accent.hex, "#2563EB")
        XCTAssertEqual(light.accentHover.hex, "#1D4ED8")
        XCTAssertEqual(light.accentMuted.hex, "#2563EB")
        XCTAssertEqual(light.accentMuted, light.accent)
    }

    func testOnAccentIsTheLabelOnTheAccentInBothAppearances() {
        // Tempered's own token, not gridline's (see `TemperColorRole.onAccent`):
        // the primary button's label is drawn on the accent fill, not on a surface.
        XCTAssertEqual(TemperPalette.dark.onAccent.hex, "#FAFAFA")
        XCTAssertEqual(TemperPalette.light.onAccent.hex, "#FAFAFA")
    }

    func testLightIsACompleteOverrideNotAPartialTint() {
        // Every surface and text token must differ between appearances; a token
        // that stayed dark in light mode is the bug this catches. The three accent
        // tokens and `onAccent` are exempt: one blue in both appearances is the
        // decision, and the label on it is the same #FAFAFA either way.
        let unchangedOnPurpose: Set<TemperColorRole> = [.accent, .accentHover, .accentMuted, .onAccent]
        let dark = TemperPalette.dark
        let light = TemperPalette.light
        for role in TemperColorRole.allCases where !unchangedOnPurpose.contains(role) {
            XCTAssertNotEqual(dark.rgb(role), light.rgb(role), "\(role) should be overridden in light appearance")
        }
    }

    // MARK: - Contrast (WCAG 2.1 AA)

    /// WCAG 2.1 relative luminance of an sRGB token.
    private func relativeLuminance(_ rgb: TemperRGB) -> Double {
        func linear(_ component: Double) -> Double {
            component <= 0.03928 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
    }

    /// WCAG 2.1 contrast ratio: 1.0 (identical) … 21.0 (black on white).
    private func contrastRatio(_ a: TemperRGB, _ b: TemperRGB) -> Double {
        let (hi, lo) = (max(relativeLuminance(a), relativeLuminance(b)),
                        min(relativeLuminance(a), relativeLuminance(b)))
        return (hi + 0.05) / (lo + 0.05)
    }

    /// Every text token against every surface it is drawn on, both appearances.
    ///
    /// The tiny scale (`micro` 10, `caption` 11, `small` 12) is *normal* text, so
    /// WCAG 1.4.3 asks 4.5:1; nothing in the app is large text. This is the gate
    /// ticket 22's criterion 4 needed: a token that fails here is a palette
    /// decision to re-take, not a test to relax.
    func testEveryTextPairClearsWCAGAAOnEverySurface() {
        let surfaces: [TemperColorRole] = [.canvas, .surface, .surfaceRaised]
        let textRoles: [TemperColorRole] = [.text, .textMuted, .accentMuted]
        for appearance in TemperAppearance.allCases {
            let palette = TemperPalette.forAppearance(appearance)
            for text in textRoles {
                for surface in surfaces {
                    let ratio = contrastRatio(palette.rgb(text), palette.rgb(surface))
                    XCTAssertGreaterThanOrEqual(
                        ratio, 4.5,
                        "\(appearance) \(text) \(palette.rgb(text).hex) on \(surface) \(palette.rgb(surface).hex) is \(ratio):1, under 4.5:1 AA for normal text"
                    )
                }
            }
        }
    }

    /// The label on the accent fill, idle and pressed.
    func testThePrimaryButtonLabelClearsWCAGAAOnTheAccent() {
        for appearance in TemperAppearance.allCases {
            let palette = TemperPalette.forAppearance(appearance)
            XCTAssertGreaterThanOrEqual(contrastRatio(palette.onAccent, palette.accent), 4.5, "\(appearance) onAccent on accent")
            XCTAssertGreaterThanOrEqual(contrastRatio(palette.onAccent, palette.accentHover), 4.5, "\(appearance) onAccent on accentHover")
        }
    }

    /// The selected keycap's ring is a component boundary, so WCAG 1.4.11 asks 3:1
    /// against the fill it is drawn on. `KeymapCanvasView` rings a selected keycap
    /// in `accentMuted`; the fill behind it is `surfaceRaised`.
    func testTheSelectedKeycapRingClearsTheComponentBoundaryMinimum() {
        for appearance in TemperAppearance.allCases {
            let palette = TemperPalette.forAppearance(appearance)
            let ratio = contrastRatio(palette.accentMuted, palette.surfaceRaised)
            XCTAssertGreaterThanOrEqual(
                ratio, 3.0,
                "\(appearance) selected-keycap ring \(palette.accentMuted.hex) on surfaceRaised \(palette.surfaceRaised.hex) is \(ratio):1, under the 3:1 WCAG asks of a component boundary"
            )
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
