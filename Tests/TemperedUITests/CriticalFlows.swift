/// The definition of done, in one place: the critical flows, each mapped onto the one
/// XCUITest that proves it against Demo Mode. It was ticket 23's five; v2's four join
/// them — the exit editor (ticket 06), the Key Selector (ticket 09), settings (ticket
/// 08) and Profiles (ticket 13) — and a flow added later belongs here too rather than
/// beside the suite.
///
/// One map, not a second map beside the first: the point of the file is that a reader can
/// see every flow the project promises in one place, and the lint stage resolves each
/// entry the same way whatever ticket added it.
///
/// ## Why this is a file and not a pile of new tests
///
/// The suite already had ticket 23's five flows — scattered across `AppShellUITests`,
/// `QuickAssignUITests`, `CombosUITests`, `UnsavedChangesUITests` and (since the round
/// trip's seam landed) `DocumentRoundTripUITests` — and each is one method because each
/// is one flow. A second copy under a "critical flows" heading would have bought the
/// suite two launches per flow and no assertion it did not already make. What was
/// missing was not coverage but **legibility**: nothing said "these, and no others, are
/// the ticket", so a reader had to reconstruct the mapping and a rename could quietly
/// retire a flow.
///
/// The v2 flows join the same way — seam 7 lists four more Demo-Mode flows, of which the
/// exit editor's is here (ticket 06), the Key Selector's (ticket 09), settings' (ticket
/// 08) and Profiles' (ticket 13) — so the list is one list rather than a v1 set and a v2
/// set that can drift apart.
///
/// So the map lives here, it is the ticket's checklist in code, and `scripts/lint.sh`
/// resolves every entry against the test file it names: a flow whose test is renamed
/// away, or deleted, fails the gate instead of leaving a green suite that no longer
/// covers the ticket's definition of done.
///
/// Nothing in the app or the suite reads this type — the gate reads it as **text**,
/// resolving each `"<TestClass>/<testMethod>"` literal with a grep, because
/// `scripts/lint.sh` must not build a test bundle to answer a question about source
/// (AGENTS.md: no test reads the checkout at run time, and the lint stage runs before
/// the build). So the type carries exactly what the checklist needs and no derived
/// accessors: `number`, `name` and `test` are the ticket's own vocabulary, and a
/// `testClass`/`testMethod` split would be one more thing to keep true for a reader
/// that does not exist.
///
/// ## What each flow must NOT be replaced by
///
/// - Flow 1 is the only one that may not use `--ui-test-demo`: it is the connect screen's
///   own button that has to work, which is the proof the affordance is not the app's
///   connect path.
/// - Flow 5 needs its own launch argument (`--ui-test-document-directory`), because a
///   native save panel cannot be clicked from XCUITest; that is the one place in this
///   suite where a seam replaces a panel rather than driving one.
/// - Flow 6 must be driven by the **toolbar control** (and its app-menu item asserted
///   beside it), not by a session method: what only a running app can prove is that the
///   click reaches the pending-ending machinery. It runs in Demo Mode, where the verb is
///   *Leave* — the keyboard's spelling, *Disconnect*, and the three answers' semantics
///   are pinned against a real session in `DisconnectTests`.
enum CriticalFlows {
    /// One flow, and the test method that proves it.
    struct Flow {
        /// The ticket's own number for the flow, so a reader can match this list to the
        /// ticket checklist without a second table.
        let number: Int

        /// What the flow proves, in the ticket's words.
        let name: String

        /// `<TestClass>/<testMethod>` — resolved by `scripts/lint.sh`, which is what
        /// keeps this list honest.
        let test: String
    }

    /// The flows, in the order the tickets list them: ticket 23's five, then v2's, by the
    /// fixed slot each holds in the spec's seam 7 list — 6 exit-editor (ticket 06), 7 the
    /// Key Selector (ticket 09), 8 settings (ticket 08), 9 Profiles (ticket 13). A slot is
    /// reserved before its ticket lands, so an arriving flow takes its own number and no
    /// other flow is renumbered — which is why settings is 8 and comes before Profiles'
    /// 9 even though ticket 13 landed first.
    static let all: [Flow] = [
        Flow(
            number: 1,
            name: "connect to Demo Mode",
            test: "AppShellUITests/testEnteringDemoModeShowsTheBannerAndAllThreeRoutesThenLeavingReturns"
        ),
        Flow(
            number: 2,
            name: "quick-assign and auto-advance",
            test: "QuickAssignUITests/testQuickAssignRelabelsAdvancesAndUndoRestores"
        ),
        Flow(
            number: 3,
            name: "combo add and edit",
            test: "CombosUITests/testTheEmptyStateIsTruthfulAndACombosRoundTripWorks"
        ),
        Flow(
            number: 4,
            name: "the unsaved-changes flow",
            test: "UnsavedChangesUITests/testAnEditShowsTheIndicatorAndSaveClearsIt"
        ),
        Flow(
            number: 5,
            name: "the export/import round trip",
            test: "DocumentRoundTripUITests/testExportThenImportRoundTripsThroughTheRailsOwnButtons"
        ),
        // v2's first flow (ticket 06): the way out of the editor — the toolbar control,
        // the confirm it raises over RAM-only edits, Cancel keeping the session, and the
        // return to the connect screen. Slot 6, the first of the seam's four, so it takes
        // 6 whether or not the flows after it have landed.
        Flow(
            number: 6,
            name: "exit the editor (disconnect with unsaved changes)",
            test: "DisconnectUITests/testDisconnectingWithUnsavedChangesAsksThenLeavesTheEditor"
        ),
        // Ticket 09: the spec's seam 7 asks the Key Selector flow to cover the modal
        // ("open, search, pick"), and ticket 10 extends the same flow to both view
        // modes rather than adding a second one.
        Flow(
            number: 7,
            name: "the Key Selector (open, search, pick)",
            test: "KeySelectorUITests/testTheKeycodeControlOpensTheSelectorSearchNarrowsItAndAPickLands"
        ),
        // Ticket 08 is the settings scene: the preference is only worth having if it
        // reaches a canvas that is already on screen, which is the one thing a unit
        // test cannot show. Slot 8, the seam's third v2 flow.
        Flow(
            number: 8,
            name: "the settings scene — switching the modifier convention relabels the keycaps",
            test: "SettingsUITests/testSwitchingTheModifierConventionRelabelsTheKeycapLive"
        ),
        // v2's flow (ticket 13): a Profile created from a live session, applied in one click
        // through the Unsaved Changes flow, and refused with named reasons by a keyboard that
        // cannot hold it. One test, three launches — create on the Temper, apply there, refuse
        // on a stock keyboard — because that is the whole of what the ticket calls a flow.
        // Slot 9: 6 (exit-editor), 7 (key selector) and 8 (settings) are the seam's other
        // three, so this entry takes the slot its ticket holds rather than the next one free.
        Flow(
            number: 9,
            name: "profiles: create from a session, apply, refuse on mismatch",
            test: "ProfilesUITests/testProfilesCreateApplyAndRefuseOnMismatch"
        ),
        // The onboarding ticket's flow, and the second one (after flow 1) that may not use
        // `--ui-test-demo`: the first-run flow covers the connect screen, so the launch that
        // drives it uses `--ui-test-onboarding` instead and lands on that screen when the
        // flow closes. Slot 10 is the next free number; flow 1 remains the only one proving
        // the connect screen's **own** button starts Demo Mode, which this flow never clicks.
        Flow(
            number: 10,
            name: "first-run onboarding — welcome, both permission steps, Ready, Skip to the connect screen",
            test: "OnboardingUITests/testFirstLaunchDrivesWelcomeThroughThePermissionStepAndSkipToTheConnectScreen"
        ),
        // The choice grid: a behaviour's fixed choices, the sheet that shows all of them, the
        // write a pick makes and its undo, and the second cell a command brings with it. Slot
        // 11 is the next free number. It had no UI coverage when the sheet landed, because the
        // Synthetic Temper described no enumeration — `&bt` now reports the two alternative
        // sets the firmware does, so the sheet is reachable in Demo Mode at all.
        Flow(
            number: 11,
            name: "a behaviour's fixed choices — the grid, the write and its undo, and the profile argument",
            test: "BehaviourChoiceUITests/testTheChoiceGridPicksWritesUndoesAndRevealsTheProfileArgument"
        ),
    ]
}
