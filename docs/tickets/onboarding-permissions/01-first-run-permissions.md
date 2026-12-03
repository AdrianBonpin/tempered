# 01: First-run permissions onboarding

**What to build:** A first-run flow that explains Tempered, offers the one permission it can
need (**Input Monitoring**), and lands on the connect screen — plus a **Permissions** section in
Settings that shows the current state and reopens the same flow.

The design follows **Vorssaint's** onboarding (the owner's reference) for its *shape*; the content
and visual language are Tempered's.

**Type:** feature

**Blocked by:** None.

**Seams:** Key-test decisions (the consent state machine) · a new onboarding step machine ·
the settings-scene XCUITest critical flow (extended, or a new flow 10).

**Status:** ready

## Design — taken from Vorssaint, adapted

Vorssaint's flow is a fixed-size sheet: scrollable content above, a pinned navigation bar below,
and a page indicator between Back and Continue. Adopt that shape and these specific decisions,
because each one is there for a reason it earned:

| Vorssaint's decision | Why it exists | What Tempered does |
| --- | --- | --- |
| Fixed window, **content in a `ScrollView`**, nav bar pinned outside it | a step taller than the window would otherwise clip the nav bar and look stuck | same: a fixed frame, content scrolls, nav bar never moves |
| **Step index persisted** (`@AppStorage`) | macOS *relaunches the app* when Screen Recording is granted mid-flow; the flow must resume | same, and it matters more here: granting Input Monitoring needs a relaunch before it takes effect |
| Nav bar = Back · **capsule page dots** (current widens in the accent) · primary button (`.defaultAction`, `.borderedProminent`) | tells you where you are in one glance without a numbered list | same, three steps |
| Steps are **data** (`enum OnboardingStep` + array) | the flow is a state machine, testable without a view | same |
| Each step headed by a **tile + title + subtitle** (56 pt tile, 19 pt bold title, 12 pt secondary subtitle) | one consistent anchor per screen | same, with Tempered's tokens |
| Permission rows as **cards** with a status pill, an explainer, and *"used by …"* | the person can see what is on and what it is for | same, and *"if you say no"* copy — Tempered's in-context card already has this voice |
| Live **status refresh** while the step is open | you grant it in System Settings and come back | poll every ~1.5 s while the flow is on screen, plus a re-check on `didBecomeActive` |
| **Open System Settings** when denied | a recorded denial never re-prompts | required here — this is the exact dead end that motivated the feature |
| A restart note where macOS needs one | permission changes may need a relaunch | say so plainly when the grant lands |
| Re-enterable later from Settings | first-run flows are skipped; the way back must exist | Settings gains a **Permissions** section |

**Three steps, not four.** Vorssaint needs a "purpose" step because it ships 80 selectable
features; Tempered has one preference and one permission, so a feature-picking step would be
theatre.

1. **Welcome** — what Tempered is in one sentence (a native macOS client for ZMK Studio: edit
   keymaps, combos and behaviours over Bluetooth or USB), plus three short rows with SF Symbols:
   *Edits land in the keyboard* / *Profiles stay on this Mac* / *Demo Mode needs no keyboard*.
   The hero band carries the app icon and the name.
2. **Input Monitoring** — the one permission. A card showing the live state (Granted / Not
   granted / Not yet asked), what it powers (the Keyboard Test only), and what happens without it
   (everything else still works; the test says so instead). Buttons: **Grant** when the state
   allows a request, **Open System Settings** when denied, nothing when granted. A restart note
   appears once it is granted.
3. **Ready** — one line, and the two things the connect screen offers: *Connect a keyboard* and
   *Try Demo Mode*, either of which closes the flow and lands on the connect screen. Skipping
   lands there too.

## Non-negotiables for this ticket

- **It never blocks.** Esc (`.cancelAction`) and a visible **Skip** close it from any step, on
  first run and when reopened. The connect screen, Demo Mode and every route stay reachable.
- **No other permission is asked for.** Bluetooth prompts itself on first scan; there is no API
  to pre-ask, and the flow must not pretend otherwise. Do not add Accessibility, Screen
  Recording, Notifications or a login item.
- **One preference stays one preference.** The Settings pane's Permissions section is a *status
  and an action*, not a setting: it must not persist a new preference, and the pane's existing
  single preference is unchanged.
- **UI-test launches must not see it.** The existing 33-test UI suite launches with
  `--ui-test-demo`; if onboarding appeared first, every test would break. Suppress onboarding for
  a UI-test launch (the `UITestLaunch` seam, inert without the argument), and give the flow its
  own UI test that launches without it and drives the sheet.
- **Reuse the consent logic that exists.** `InputMonitoringAccess` (granted / denied /
  notDetermined) and `InputMonitoringConsent` already own the states and the sentences; the
  onboarding step must read that same source so the flow and the Keyboard Test cannot disagree.
  Extend it rather than writing a second copy of the wording.
- **Accessibility is part of it.** Every step is reachable and readable by VoiceOver: a heading
  trait per step, the page dots announced as "Step 2 of 3", the status pill spoken, and the
  cards as single elements with label + value. Keyboard-only completion must be possible.

## Acceptance criteria

- [ ] On first launch the flow appears once, covering the connect screen; after Skip or Ready it
      never reappears on its own, and the recorded flag is persisted outside the checkout.
- [ ] Every step is skippable: Skip closes the flow, Esc closes the flow, and neither grants nor
      denies anything.
- [ ] The step index survives a relaunch mid-flow — quit on step 2, reopen, and the flow resumes
      on step 2 (this is the macOS-relaunches-on-grant case).
- [ ] The Input Monitoring step shows the live state, updates within ~2 s of a change made in
      System Settings, offers **Grant** when a request can still be made and **Open System
      Settings** when the state is denied, and says a relaunch may be needed once granted.
- [ ] Granting from the flow does not start any observation, seize any device, or change any
      behaviour except the consent state; the Keyboard Test remains the only observer.
- [ ] Settings gains a **Permissions** section showing the current Input Monitoring state with a
      button that reopens the same flow, and the pane still holds exactly one preference.
- [ ] A UI test drives the flow end to end (first launch without `--ui-test-demo`: welcome →
      continue → permission step → skip → connect screen), registered in `CriticalFlows` so lint
      resolves it.
- [ ] The existing 33 UI tests still pass unchanged, and the full unit suite stays green.
- [ ] No new entitlement; `Signing/Tempered.entitlements` stays empty.

## Notes

- Spec: Amendment 3 (`docs/superpowers/specs/2026-12-02-tempered-v2.md#amendments`), which records
  the departure from "requested only when the Keyboard Test opens".
- ADR: [0006](../../adr/0006-first-run-permission-onboarding.md), which preserves the rules that
  still bind (no launch-time ask by the app, optional permission, no entitlement, never seize,
  no Keyboard Test in Demo Mode).
- The Keyboard Test keeps its own in-context consent card. Two routes to one grant, one copy
  source, one state machine.
