import XCTest
@testable import Tempered

/// The editor shell's own logic (v2 spec seam 6): the sidebar's sections, the
/// document rail's collapse, and the words the chrome uses for the lock.
///
/// These are not view tests. `EditorSidebarSection` is the sidebar's shape as data
/// — the spec fixes Session → Editor → Profiles, and tickets 06, 11, 15 and 16
/// extend the sections rather than re-deriving an order in a view — and the rail's
/// collapse is session state, so it is asserted through the session that owns it.
/// What a view test would add (that a section is drawn above another, that the
/// canvas widens) is asserted where it can be: `AppShellUITests` and
/// `RightRailUITests`, on Demo Mode.
@MainActor
final class EditorShellTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - The sidebar's sections

    /// The spec's one fixed order: the keyboard in front of you, then what you
    /// change on it, then what you kept from it.
    func testTheSidebarIsSessionThenEditorThenProfiles() {
        XCTAssertEqual(
            EditorSidebarSection.allCases,
            [.session, .editor, .profiles],
            "the order is data, not the order a view happens to write its rows in"
        )
        XCTAssertEqual(EditorSidebarSection.allCases.map(\.title), ["Session", "Editor", "Profiles"])
    }

    /// Session is first because the sidebar opens with what it is connected to —
    /// the v1 shell had it last, under the routes.
    func testSessionIsTheFirstSectionAndEditorTheSecond() {
        let drawn = EditorSidebarSection.allCases.filter(\.isPopulated)
        XCTAssertEqual(drawn, [.session, .editor, .profiles])
        XCTAssertEqual(drawn.first, .session)
        XCTAssertEqual(drawn.dropFirst().first, .editor)
    }

    /// Profiles was declared in the order before it had rows; ticket 11 gave it a store, so
    /// the third section is drawn — with rows, or with the empty state that explains itself.
    /// A section is never a heading over nothing.
    func testEverySectionIsDrawnNowThatProfilesHasAStore() {
        XCTAssertTrue(EditorSidebarSection.profiles.isPopulated)
        XCTAssertTrue(EditorSidebarSection.session.isPopulated)
        XCTAssertTrue(EditorSidebarSection.editor.isPopulated)
        XCTAssertEqual(EditorSidebarSection.allCases.filter(\.isPopulated), EditorSidebarSection.allCases)
    }

    /// A route belongs to the Editor section by `AppRoute.allCases`, so ticket 16's
    /// Keyboard Test is a route case rather than a fourth section.
    func testTheEditorSectionListsEveryRouteInSidebarOrder() {
        XCTAssertEqual(EditorSidebarSection.editor.routes, AppRoute.allCases)
        XCTAssertEqual(
            EditorSidebarSection.editor.routes.map(\.title),
            ["Keymap", "Combos", "Behaviours", "Keyboard Test"]
        )
    }

    /// Session is the session's own facts (device, kind, lock) and Profiles is a
    /// stored list; neither is a route list.
    func testSessionAndProfilesListNoRoutes() {
        XCTAssertTrue(EditorSidebarSection.session.routes.isEmpty)
        XCTAssertTrue(EditorSidebarSection.profiles.routes.isEmpty)
    }

    // MARK: - A section's prose lives behind its ⓘ

    /// The owner's layout note: two paragraphs explained Profiles *in the list*, where they ate
    /// the rows' room. They are the section's now — same words, behind the ⓘ in its heading —
    /// and this pins both halves: the copy is the copy the rest of the app reads
    /// (`ProfileSectionCopy`), and it is the section's `info` value, not something a view wrote
    /// for itself. The lint stage refuses a copy of either constant drawn back into the list.
    func testTheProfilesProseIsTheSectionsOwnAndItIsVerbatim() throws {
        let info = try XCTUnwrap(
            EditorSidebarSection.profiles.info,
            "Profiles carries the ⓘ the owner asked for: what a Profile is, and what an import checks"
        )

        XCTAssertEqual(info.title, "About Profiles")
        XCTAssertEqual(
            info.paragraphs.map(\.text),
            [ProfileSectionCopy.emptyDetail, ProfileSectionCopy.importNote],
            "the words are the ones the app already reads, not a summary of them"
        )
        XCTAssertEqual(
            info.paragraphs.map(\.id),
            ["sidebar.profiles.empty.detail", "sidebar.profiles.import.note"],
            "each paragraph keeps the identifier it was drawn under in the list, so VoiceOver and the UI tests reach it"
        )

        // The one-line empty state stays in the list beside the rows: it is short, and it names
        // what is missing rather than explaining what a Profile is.
        XCTAssertEqual(ProfileSectionCopy.emptyHeadline, "No Profiles yet")
        XCTAssertFalse(
            info.paragraphs.contains { $0.text == ProfileSectionCopy.emptyHeadline },
            "the headline is not what the ⓘ is for"
        )
    }

    /// …and no section whose heading is only a heading grows one: an ⓘ over nothing is a promise
    /// the app has not kept.
    func testOnlyASectionWithProseCarriesAnInfoValue() {
        XCTAssertNil(EditorSidebarSection.session.info)
        XCTAssertNil(EditorSidebarSection.editor.info)
        XCTAssertNotNil(EditorSidebarSection.profiles.info)
    }

    // MARK: - "Routes" is retired from user-facing copy

    /// The glossary's flagged ambiguity, resolved by the v2 spec: the section is
    /// **Editor**. Every string the chrome puts on screen is collected here so a
    /// reintroduction fails one test rather than surviving a screenshot review.
    func testNoUserFacingShellCopySaysRoutes() {
        var copies: [String] = EditorSidebarSection.allCases.map(\.title)
        copies += AppRoute.allCases.map(\.title)

        for route in AppRoute.allCases {
            for unavailability in [RouteUnavailability.notOnThisKeyboard, .notConfirmed] {
                copies.append(unavailability.badge)
                copies.append(unavailability.explanation(for: route))
            }
        }

        // Every shape of availability a session can have, so a row's tooltip is
        // read in both of its forms: closed, and open.
        for availability in [RouteAvailability(), stockAvailability(), temperAvailability()] {
            for route in AppRoute.allCases {
                copies.append(availability.rowHelp(for: route))
            }
        }

        for copy in copies {
            XCTAssertFalse(
                copy.lowercased().contains("route"),
                "\"Routes\" is retired from user-facing copy (GLOSSARY.md): got \(copy)"
            )
        }
    }

    /// The one sentence the sidebar shows when a route is closed, in the section
    /// that lists the routes — short enough for a 210pt column, and naming the
    /// probe's own answer.
    func testTheClosedSummaryNamesTheProbesAnswerWithoutSayingRoutes() {
        XCTAssertEqual(
            stockAvailability().unavailableSummary,
            "Combos and Behaviours are not available: this keyboard answered not found."
        )
        XCTAssertEqual(
            RouteAvailability().unavailableSummary,
            "Combos and Behaviours open once the keyboard confirms it has them."
        )
        XCTAssertNil(
            temperAvailability().unavailableSummary,
            "nothing is closed on the fork, so the sidebar says nothing"
        )
    }

    // MARK: - Availability fixtures

    private func stockAvailability() -> RouteAvailability {
        var probed = ProbedCapabilities()
        probed.combos = .unsupported
        probed.customBehaviors = .unsupported
        return RouteAvailability(capabilities: probed)
    }

    private func temperAvailability() -> RouteAvailability {
        var probed = ProbedCapabilities()
        probed.combos = .supported
        probed.customBehaviors = .supported
        return RouteAvailability(capabilities: probed)
    }

    // MARK: - The lock, in the header

    /// With the toolbar's read-out gone, the route header states the lock on every
    /// route. It is a word, not the sidebar's sentence: the header shares its line
    /// with the route's title.
    func testTheRouteHeaderStatesTheLockInOneWord() async {
        let session = EditorSession()
        XCTAssertEqual(session.lockWord, "Lock unknown", "an unanswered lock state fails closed and says so")

        await session.startDemo(.temper)
        XCTAssertEqual(session.lockWord, "Unlocked")

        let locked = EditorSession()
        await locked.startDemo(.lockedTemper)
        XCTAssertEqual(locked.lockWord, "Locked")
    }

    // MARK: - The document rail

    /// The rail starts **collapsed**, and the one toggle is the only way it moves.
    ///
    /// The owner's layout note: the canvas is what the editor is for, so a session opens
    /// with the rail away and one toolbar click brings it back. The state is still the
    /// session's, and the toggle still the only thing that writes it.
    func testTheDocumentRailStartsCollapsedAndOpensOnTheOneToggle() async {
        let session = EditorSession()
        await session.startDemo(.temper)

        XCTAssertTrue(session.isDocumentRailCollapsed, "a session opens with the rail put away")

        session.toggleDocumentRail()
        XCTAssertFalse(session.isDocumentRailCollapsed)

        session.toggleDocumentRail()
        XCTAssertTrue(session.isDocumentRailCollapsed)
    }

    /// "The collapse state is per session" (spec, Implementation Decisions): a
    /// route change, a re-read or an unlock must not move the rail, because the
    /// person set it and the shell should not undo that while they work.
    func testTheRailHoldsItsStateThroughReadsAndAnUnlock() async {
        let session = EditorSession()
        await session.startDemo(.lockedTemper)
        // The session opens collapsed; the per-session half is the *opened* rail staying
        // opened, which is the state a read could restore away.
        session.toggleDocumentRail()
        XCTAssertFalse(session.isDocumentRailCollapsed)

        // The two facts that re-run every route's load in a live session.
        session.documentStateDidChange()
        await session.runSyntheticUnlock()

        XCTAssertEqual(session.lockState, .unlocked)
        XCTAssertFalse(
            session.isDocumentRailCollapsed,
            "a read or an unlock is not a reason to undo the person's layout choice"
        )
    }

    /// …and it does not outlive the session it belonged to: a different keyboard is
    /// a different editor, so the next session starts collapsed whether the last one
    /// was opened or closed.
    func testANewSessionStartsWithTheRailCollapsed() async {
        let session = EditorSession()
        await session.startDemo(.temper)
        session.toggleDocumentRail()
        XCTAssertFalse(session.isDocumentRailCollapsed)

        session.leave()
        XCTAssertTrue(session.isDocumentRailCollapsed, "leaving the editor puts the rail away")

        await session.startDemo(.temper)
        XCTAssertTrue(session.isDocumentRailCollapsed)
    }
}
