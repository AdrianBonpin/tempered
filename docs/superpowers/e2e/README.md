# End-to-end evidence — Tempered v2

The v2 spec opts in to E2E (**Testing Decisions**, seam 7): the four new Demo-Mode flows join
the five that shipped with v1, and all nine are enforced by `scripts/lint.sh` so a rename cannot
quietly retire one. This directory records the run that passed on the integrated branch.

## How the gate is run

```sh
./scripts/ui-test.sh     # the whole XCUITest bundle; takes the machine-wide test lock
```

The suite needs a **local GUI (Aqua) session** — there is no headless substitute for XCUITest
(see AGENTS.md). It also fails misleadingly when a second copy of the app is running: every
worktree builds the same bundle identifier, so XCTest finds whichever window it locates first.
`scripts/ui-test.sh` warns when another `Tempered` is alive; quit it before a run.

## The run this evidence records

| | |
| --- | --- |
| Commit | `59a73ee` on `feat/tempered-v2` |
| Base | `prod` @ `a76d73c` |
| Command | `./scripts/check.sh` then `./scripts/ui-test.sh` |
| `check.sh` | passed — layout staleness, icon slots, lint (6 guards), generate, build, 1168 unit tests |
| `ui-test.sh` | **33 UI tests, 0 failures**, 269.8 s |
| Flow map | nine flows, all resolve, all numbers distinct |

## The flows

| # | Flow | Test | Result |
| --- | --- | --- | --- |
| 1 | connect to Demo Mode | `AppShellUITests/testEnteringDemoModeShowsTheBannerAndAllThreeRoutesThenLeavingReturns` | passed 5.667 s |
| 2 | quick-assign and auto-advance | `QuickAssignUITests/testQuickAssignRelabelsAdvancesAndUndoRestores` | passed 9.515 s |
| 3 | combo add and edit | `CombosUITests/testTheEmptyStateIsTruthfulAndACombosRoundTripWorks` | passed 11.581 s |
| 4 | the unsaved-changes flow | `UnsavedChangesUITests/testAnEditShowsTheIndicatorAndSaveClearsIt` | passed 6.176 s |
| 5 | the export/import round trip | `DocumentRoundTripUITests/testExportThenImportRoundTripsThroughTheRailsOwnButtons` | passed 9.251 s |
| 6 | exit the editor (disconnect with unsaved changes) | `DisconnectUITests/testDisconnectingWithUnsavedChangesAsksThenLeavesTheEditor` | passed 10.738 s |
| 7 | the Key Selector (open, search, pick) | `KeySelectorUITests/testTheKeycodeControlOpensTheSelectorSearchNarrowsItAndAPickLands` | passed 15.063 s |
| 8 | the Settings scene (switch the modifier convention) | `SettingsUITests/testSwitchingTheModifierConventionRelabelsTheKeycapLive` | passed 6.715 s |
| 9 | Profiles (create, apply, refuse on mismatch) | `ProfilesUITests/testProfilesCreateApplyAndRefuseOnMismatch` | passed 17.007 s |

Flows 6–9 are the v2 additions (tickets 06, 09, 08 and 13). One file per flow sits beside this
one, with its own test identifier and result.

## What this gate does NOT cover

- **The Keyboard Test** (tickets 16, 17). It is deliberately absent from Demo Mode — a synthetic
  keyboard cannot be tested and must not pretend — so no XCUITest can drive it. Its decisions are
  covered by the pure seam tests, and real capture is unverified on hardware (see below).
- **Anything needing hardware.** Tickets 15, 16 and 17 each leave one hardware criterion unticked
  on purpose; spec open question 1 (the BLE peripheral → virtual HID node mapping) is still open.
  Ticket 05's firmware flip *was* confirmed on hardware and that is recorded in its own ticket.
- **Pixel appearance.** Flows assert on the accessibility tree, which does not move with the
  window, rather than on drawn coordinates.

## Known environmental flake, not a product defect

A UI run can fail when another app's full-screen window overlays the test app —
`Found 1 interrupting element … from Application '…'` — or when a second copy of Tempered
relaunches mid-suite and re-activates the window, which dismisses transient popovers. Both were
observed during this run and both passed on a clean re-run. Treat such a failure as environmental
only after checking `pgrep -fl Tempered.app` and foreground window ownership; do not mark a test
flaky to silence it.
