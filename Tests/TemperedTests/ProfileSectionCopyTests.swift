import XCTest
@testable import Tempered

/// The Profiles section's words: an empty state that explains itself, a failed store that
/// names itself, and a vocabulary that stays the glossary's.
///
/// The copy is data (`ProfileSectionCopy`) rather than a view body so it can be read here —
/// the same division `StockSettingsReset` makes for the rail's destructive verb. What a
/// view test would add (that the words are on screen, in the sidebar's third section) is
/// asserted in `AppShellUITests`/`ProfilesUITests`, on Demo Mode.
final class ProfileSectionCopyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// The ticket's second criterion: with no profiles the section **explains itself and
    /// points at the save action** — by its own name, not "use the button above".
    func testTheEmptyStateExplainsItselfAndPointsAtTheSaveAction() {
        XCTAssertFalse(ProfileSectionCopy.emptyHeadline.isEmpty)
        XCTAssertTrue(
            ProfileSectionCopy.emptyDetail.contains(ProfileSectionCopy.saveAction)
                || ProfileSectionCopy.emptyDetail.contains("Save the current state"),
            "the empty state points at the action that fills it: \(ProfileSectionCopy.emptyDetail)"
        )
        XCTAssertTrue(ProfileSectionCopy.saveAction.hasPrefix("Save current state as Profile"))
    }

    /// ADR 0003's sentence, in the place a first-run user reads it: a Profile is kept by
    /// the app, never written to the keyboard.
    func testTheEmptyStateSaysWhereAProfileLives() {
        XCTAssertTrue(ProfileSectionCopy.emptyDetail.contains("never written to the keyboard"))
        XCTAssertTrue(ProfileSectionCopy.emptyDetail.contains("kept by Tempered"))
    }

    /// A failed store is named, and says the file was left alone — which is the promise the
    /// model keeps by refusing to save over an unreadable store.
    func testTheFailedStoreCopyNamesTheStoreAndPromisesItWasLeftAlone() {
        XCTAssertTrue(ProfileSectionCopy.failedHeadline.contains("Profiles store"))
        XCTAssertTrue(ProfileSectionCopy.failedDetail.contains("nothing has been changed on disk"))
    }

    /// A disabled action is never a mystery: with no keyboard, or a locked one, the tooltip
    /// says which.
    func testTheSaveActionExplainsWhyItIsUnavailable() {
        XCTAssertEqual(ProfileSectionCopy.saveHelp(isLocked: false, hasKeyboard: false), "A Profile is taken from a connected keyboard.")
        XCTAssertTrue(
            ProfileSectionCopy.saveHelp(isLocked: true, hasKeyboard: true)?.contains("Unlock") ?? false
        )
        XCTAssertNotNil(ProfileSectionCopy.saveHelp(isLocked: false, hasKeyboard: true))
    }

    /// A row says the three things it draws, and the tooltip records where the profile came
    /// from — the fact ticket 13's refusal will name.
    func testARowNamesItsIconColourAndTitleAndWhereItCameFrom() {
        let profile = ProfileFixtures.profile(title: "Travel board", icon: .flame, color: .amber)

        XCTAssertEqual(ProfileSectionCopy.rowLabel(profile), "Travel board, Amber, Flame")

        let help = ProfileSectionCopy.rowHelp(profile)
        XCTAssertTrue(help.contains("Travel board"))
        XCTAssertTrue(help.contains(TemperProfile.deviceName))
        XCTAssertTrue(help.contains("2026-12-02T09:30:00Z"))
        XCTAssertTrue(help.contains("never makes the profile the keyboard's state"))
    }

    /// The glossary's `_Avoid_` list, kept where a person reads it: a Profile is never a
    /// "preset", and nothing is ever "active" (ADR 0003).
    func testTheSectionsVocabularyStaysTheGlossarys() {
        let copies = [
            ProfileSectionCopy.saveAction,
            ProfileSectionCopy.emptyHeadline,
            ProfileSectionCopy.emptyDetail,
            ProfileSectionCopy.reading,
            ProfileSectionCopy.failedHeadline,
            ProfileSectionCopy.failedDetail,
            ProfileSectionCopy.rowHelp(ProfileFixtures.profile()),
        ]

        for copy in copies {
            for retired in ["preset", "Preset", "active layout", "Active Profile", "offline mode"] {
                XCTAssertFalse(copy.contains(retired), "\(retired) is retired vocabulary: \(copy)")
            }
        }
    }
}
