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

    // MARK: - Criterion 1 and 3: the manage verbs, in words

    /// Every verb the popover offers is named where a person reads it, and the delete
    /// confirmation names the one profile it drops — by its title, which is what the ticket
    /// asks for ("names what it drops").
    func testTheManagePopoverOffersTheTicketsVerbsAndDeleteNamesItsProfile() {
        let profile = ProfileFixtures.profile(title: "Travel board")

        XCTAssertEqual(ProfileSectionCopy.manageLabel(profile), "Manage Travel board")
        XCTAssertEqual(
            Set([
                ProfileSectionCopy.duplicateAction,
                ProfileSectionCopy.deleteAction,
                ProfileSectionCopy.titleLabel,
                ProfileSectionCopy.iconLabel,
                ProfileSectionCopy.colorLabel,
            ]),
            ["Duplicate", "Delete Profile…", "Title", "Icon", "Colour"],
            "rename (Title), re-icon (Icon), re-colour (Colour), duplicate, delete"
        )

        XCTAssertTrue(
            ProfileSectionCopy.deleteTitle(profile).contains("Travel board"),
            "the confirmation names the Profile it drops: \(ProfileSectionCopy.deleteTitle(profile))"
        )
        XCTAssertTrue(
            ProfileSectionCopy.deleteAction.hasSuffix("…"),
            "a destructive verb is spelled with the ellipsis that promises a confirmation"
        )
    }

    /// The confirmation's body is the promise the model keeps structurally: the stored
    /// Profile goes, the keyboard does not change, and the drop is not undoable.
    func testTheDeleteConfirmationSaysWhatItDropsAndWhatItDoesNot() {
        let detail = ProfileSectionCopy.deleteDetail

        XCTAssertTrue(detail.contains("stored Profile is removed"), detail)
        XCTAssertTrue(detail.contains("cannot be undone"), detail)
        XCTAssertTrue(detail.contains("Nothing on the keyboard changes"), detail)
        XCTAssertTrue(
            ProfileSectionCopy.deleteHelp(ProfileFixtures.profile(title: "Travel board"))
                .contains("Travel board"),
            "the delete tooltip names the profile too"
        )
    }

    /// A duplicate is described as independent, because that is the guarantee (its own id,
    /// its own edits) and not a detail a person should have to discover.
    func testTheDuplicateActionSaysTheCopyIsIndependent() {
        XCTAssertTrue(ProfileSectionCopy.duplicateHelp.contains("independent"))
        XCTAssertTrue(ProfileSectionCopy.duplicateHelp.contains("never changes the other"))
    }

    /// The glossary's `_Avoid_` list, kept where a person reads it: a Profile is never a
    /// "preset", and nothing is ever "active" (ADR 0003).
    func testTheSectionsVocabularyStaysTheGlossarys() {
        let profile = ProfileFixtures.profile()
        let copies = [
            ProfileSectionCopy.saveAction,
            ProfileSectionCopy.emptyHeadline,
            ProfileSectionCopy.emptyDetail,
            ProfileSectionCopy.reading,
            ProfileSectionCopy.failedHeadline,
            ProfileSectionCopy.failedDetail,
            ProfileSectionCopy.rowHelp(profile),
            ProfileSectionCopy.manageLabel(profile),
            ProfileSectionCopy.manageHelp,
            ProfileSectionCopy.manageTitle,
            ProfileSectionCopy.titleLabel,
            ProfileSectionCopy.titleHelp,
            ProfileSectionCopy.iconLabel,
            ProfileSectionCopy.colorLabel,
            ProfileSectionCopy.duplicateAction,
            ProfileSectionCopy.duplicateHelp,
            ProfileSectionCopy.deleteAction,
            ProfileSectionCopy.deleteHelp(profile),
            ProfileSectionCopy.deleteTitle(profile),
            ProfileSectionCopy.deleteDetail,
            ProfileSectionCopy.deleteConfirmLabel,
            ProfileSectionCopy.doneLabel,
            ProfileSectionCopy.writing,
        ]

        for copy in copies {
            for retired in ["preset", "Preset", "active layout", "Active Profile", "offline mode"] {
                XCTAssertFalse(copy.contains(retired), "\(retired) is retired vocabulary: \(copy)")
            }
        }
    }
}
