import SwiftUI
import XCTest
@testable import Tempered

/// When a Profile row shows its verbs — the rule, as a value, so it is pinned here rather than
/// buried in a view body.
///
/// The defect it exists for is a row whose three verbs ran out of width. The other half of that
/// fix is quieter: a row at rest should show only its colour dot, its icon and its title, and the
/// verbs should arrive when the row is in play. What matters beyond "hover works" is that **no
/// one input is the only way in** — a rule that reveal needed a pointer would take every verb away
/// from a keyboard user — and that reduced motion removes the fade rather than shortening it.
final class ProfileRowRevealTests: XCTestCase {
    /// At rest the row is quiet: the dot, the icon and the title, and nothing else.
    func testARestingRowIsNotRevealed() {
        XCTAssertFalse(ProfileRowReveal().isRevealed, "a row nobody is touching must not draw its verbs")
    }

    /// Each of the three facts is enough on its own. This is the test that says the reveal is
    /// never pointer-only: hover is one of three ways in, not the way in.
    func testAnyOneOfHoverSelectionOrFocusRevealsTheVerbs() {
        let inputs: [(String, ProfileRowReveal)] = [
            ("the pointer is over the row", ProfileRowReveal(isHovered: true)),
            ("the row is the one in use", ProfileRowReveal(isSelected: true)),
            ("the keyboard is in the row", ProfileRowReveal(isFocused: true)),
        ]

        for (reason, reveal) in inputs {
            XCTAssertTrue(reveal.isRevealed, "the verbs must be drawn when \(reason)")
        }
    }

    /// The three facts together are still one reveal — no double-drawing, no state where two of
    /// them say different things.
    func testTheFactsComposeWithoutACountOfThem() {
        let all = ProfileRowReveal(isHovered: true, isSelected: true, isFocused: true)
        XCTAssertTrue(all.isRevealed)
        XCTAssertEqual(all, ProfileRowReveal(isHovered: true, isSelected: true, isFocused: true))
    }

    /// Reduced motion is not a shorter fade: it is no transition at all, because the motion is the
    /// only thing the animation adds.
    func testReducedMotionRemovesTheFadeRatherThanShorteningIt() {
        let reveal = ProfileRowReveal(isHovered: true)
        XCTAssertNil(
            reveal.animation(reduceMotion: true),
            "a person who asked for reduced motion still gets an animated reveal"
        )
        XCTAssertNotNil(reveal.animation(reduceMotion: false), "the ordinary reveal has no fade at all")
    }

    /// The fade is an affordance arriving, not an entrance: short enough that it cannot read as a
    /// transition, which is the whole reason it is not the theme's curve.
    func testTheFadeIsBrief() {
        XCTAssertGreaterThan(ProfileRowReveal.fade, 0)
        XCTAssertLessThanOrEqual(ProfileRowReveal.fade, 0.2)
    }

    // MARK: - The availability the Apply verb is drawn from

    /// Apply is offered exactly when there is a keyboard to validate against, it is unlocked, and
    /// no other apply is running — the three facts its tooltip names.
    func testApplyIsOfferedOnlyWithAnUnlockedKeyboardAndNothingInFlight() {
        XCTAssertTrue(ProfileApplyAvailability(hasKeyboard: true, isLocked: false, isBusy: false).isAvailable)
        XCTAssertFalse(ProfileApplyAvailability(hasKeyboard: false, isLocked: false, isBusy: false).isAvailable)
        XCTAssertFalse(ProfileApplyAvailability(hasKeyboard: true, isLocked: true, isBusy: false).isAvailable)
        XCTAssertFalse(ProfileApplyAvailability(hasKeyboard: true, isLocked: false, isBusy: true).isAvailable)
    }
}
