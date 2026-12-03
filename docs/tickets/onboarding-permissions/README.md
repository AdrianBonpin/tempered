# Onboarding and permissions

A small follow-up to the shipped v2 work: a first-run flow that offers the app's permissions
before they are needed, and a way back to them afterwards.

**Requested by:** the owner, after testing the v2 build on a real Temper. Input Monitoring had been
denied earlier, macOS never re-prompts after a denial, and the Keyboard Test could therefore only
report the dead end — not help someone out of it.

**Design reference:** Vorssaint's onboarding (fixed sheet, scrollable content over a pinned
navigation bar, capsule page dots, per-step header tile, permission cards with a live status pill,
re-enterable from Settings). Tempered keeps its own visual language and vocabulary; see the ticket
for which of those decisions were adopted and why.

**One decision changed after the owner used it on hardware:** the flow is shown **at most once per
install**, and records that it has been shown when it *presents* rather than when it is dismissed.
The persisted step index was dropped with it — nothing about a step is stored — because the two
together let an interrupted flow greet a person again on every launch. See the ticket's
"Once, and only once" section.

## Governing documents

- **Spec amendment:** [Amendment 3](../../superpowers/specs/2026-12-02-tempered-v2.md#amendments) —
  Input Monitoring is also offered once at first run, and the Settings pane gains a Permissions
  section. It names what the original rule protected and what it gives up. Ticket 02's
  [Amendment 4](../../superpowers/specs/2026-12-02-tempered-v2.md#amendments) adds the second
  consent, and the Accessibility step that offers it.
- **ADRs:** [0006 — first-run permissions onboarding](../../adr/0006-first-run-permission-onboarding.md),
  and [0007 — the Keyboard Test may capture keystrokes while it is open](../../adr/0007-keyboard-test-capture.md).
  ADR 0007 supersedes ADR 0006's "one permission, three steps" premise; the flow is four steps.
- **Glossary:** no new vocabulary for the flow itself — it uses **Keyboard Test**, **Demo Mode**
  and **Input Monitoring** as the glossary defines them. Ticket 02 adds two terms, **Capture** and
  **Accessibility**, for the capability it brings.

## Ticket

| Ticket | Blocked by | Delivers |
| --- | --- | --- |
| [01](01-first-run-permissions.md) | None | The flow, the present-once rule, the live consent state, and the Settings Permissions section |
| [02](02-keyboard-test-capture.md) | None | Capture while the test is open, the Accessibility step, and the lint guard that keeps one event tap |
