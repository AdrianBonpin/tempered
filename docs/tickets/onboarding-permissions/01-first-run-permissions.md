# 01: First-run permissions onboarding

**What to build:** A first-run flow that explains Tempered, offers the permissions it can
need (**Input Monitoring**, and **Accessibility** once [ticket 02](02-keyboard-test-capture.md)
added capture), and lands on the connect screen — plus a **Permissions** section in Settings that
shows each consent's current state and reopens the same flow.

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
| **Step index persisted** (`@AppStorage`) | Vorssaint resumes a flow interrupted by the relaunch macOS performs when Screen Recording is granted mid-flow | **not adopted** (changed after the owner used the shipped flow): a persisted index plus a completion written at dismissal means an interrupted flow greets the person on every launch. The show is recorded when the flow *presents*, and nothing about a step is stored (see "Once, and only once") |
| Nav bar = Back · **capsule page dots** (current widens in the accent) · primary button (`.defaultAction`, `.borderedProminent`) | tells you where you are in one glance without a numbered list | same, four steps |
| Steps are **data** (`enum OnboardingStep` + array) | the flow is a state machine, testable without a view | same |
| Each step headed by a **tile + title + subtitle** (56 pt tile, 19 pt bold title, 12 pt secondary subtitle) | one consistent anchor per screen | same, with Tempered's tokens |
| Permission rows as **cards** with a status pill, an explainer, and *"used by …"* | the person can see what is on and what it is for | same, and *"if you say no"* copy — Tempered's in-context card already has this voice |
| Live **status refresh** while the step is open | you grant it in System Settings and come back | poll every ~1.5 s while the flow is on screen, plus a re-check on `didBecomeActive` |
| **Open System Settings** when denied | a recorded denial never re-prompts | required here — this is the exact dead end that motivated the feature |
| A restart note where macOS needs one | permission changes may need a relaunch | say so plainly when the grant lands |
| Re-enterable later from Settings | first-run flows are skipped; the way back must exist | Settings gains a **Permissions** section |

**Four steps, not more.** Vorssaint needs a "purpose" step because it ships 80 selectable
features; Tempered has one preference and two permissions, so a feature-picking step would be
theatre. This ticket shipped three steps, and [ticket 02](02-keyboard-test-capture.md) made it
four: capture needs a second, separate consent (**Accessibility** beside **Input Monitoring**),
and each consent is its own step because they are separate decisions with different
consequences (ADR 0007).

1. **Welcome** — what Tempered is in one sentence (a native macOS client for ZMK Studio: edit
   keymaps, combos and behaviours over Bluetooth or USB), plus three short rows with SF Symbols:
   *Edits land in the keyboard* / *Profiles stay on this Mac* / *Demo Mode needs no keyboard*.
   The hero band carries the app icon and the name.
2. **Input Monitoring** — the first permission. A card showing the live state (Granted / Not
   granted / Not yet asked), what it powers (the Keyboard Test only), and what happens without it
   (everything else still works; the test says so instead). Buttons: **Grant** when the state
   allows a request, **Open System Settings** when denied, nothing when granted. A restart note
   appears once it is granted.
3. **Accessibility** — the second permission, in the same card and with the same three states,
   its own request and its own System Settings path ([ticket 02](02-keyboard-test-capture.md)).
   It is the consent **capture** needs, and the card says so: watching a keyboard is not the same
   as holding its keys back from the app behind the window.
4. **Ready** — a summary of what is true at that moment (the live state of **both** consents, from
   the same `InputMonitoringConsent` and `AccessibilityConsent` their steps drew, and whether a
   keyboard is connected), then three "what next" rows with SF Symbols — *Edit a keymap*,
   *Explore the editor in Demo Mode*, *Open the Keyboard Test* (which needs the permissions) —
   and then the step's ending, the two things the connect screen offers: *Connect a keyboard* and
   *Try Demo Mode*, either of which closes the flow and lands on the connect screen. Skipping
   lands there too.

## Once, and only once

Decided after the flow had been used on hardware. The first build recorded completion when the flow
was **finished or skipped**, and persisted the step index so an interrupted flow resumed. Together
those nagged: someone who quit on step 2, or whose app relaunched mid-flow, met the flow again on
every launch until they finished it.

The rule now:

- the flow appears **at most once per install**, and the flag is written the moment it is
  **presented** — every exit (Skip, Escape, Ready's action, quitting the app mid-flow) is final;
- **nothing about a step is persisted**, so a relaunch cannot resume or reopen the flow. The
  in-session step machine (Back and Continue within one presentation) is unchanged;
- the only way back is **deliberate**: Settings › Permissions › *Open Setup*, and the Keyboard
  Test's own in-context consent card. Neither clears the flag, so closing a reopened flow leaves the
  app as onboarded as it found it.

`OnboardingTests` pins each clause: presented-once records immediately, a second model over the same
store presents nothing, quitting mid-flow (or a mid-flow relaunch) never brings it back, every exit
closes the flow and grants nothing, and reopening keeps the completion. `--ui-test-onboarding` still
shows the flow on every run because its suite is cleared as the launch starts.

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
- [ ] **At most once per install.** The show is recorded when the flow is *presented*, so quitting
      on step 2 (or a relaunch mid-flow, the macOS-relaunches-on-grant case) never brings it back;
      the next launch is simply onboarded, and no step resumes.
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
