# Onboarding and permissions

A small follow-up to the shipped v2 work: a first-run flow that offers the app's one permission
before it is needed, and a way back to it afterwards.

**Requested by:** the owner, after testing the v2 build on a real Temper. Input Monitoring had been
denied earlier, macOS never re-prompts after a denial, and the Keyboard Test could therefore only
report the dead end — not help someone out of it.

**Design reference:** Vorssaint's onboarding (fixed sheet, scrollable content over a pinned
navigation bar, capsule page dots, per-step header tile, permission cards with a live status pill,
persisted step index, re-enterable from Settings). Tempered keeps its own visual language and
vocabulary; see the ticket for which of those decisions were adopted and why.

## Governing documents

- **Spec amendment:** [Amendment 3](../../superpowers/specs/2026-12-02-tempered-v2.md#amendments) —
  Input Monitoring is also offered once at first run, and the Settings pane gains a Permissions
  section. It names what the original rule protected and what it gives up.
- **ADR:** [0006 — first-run permissions onboarding](../../adr/0006-first-run-permission-onboarding.md).
- **Glossary:** no new vocabulary. The flow uses **Keyboard Test**, **Demo Mode** and
  **Input Monitoring** as the glossary defines them.

## Ticket

| Ticket | Blocked by | Delivers |
| --- | --- | --- |
| [01](01-first-run-permissions.md) | None | The flow, the persisted step, the live consent state, and the Settings Permissions section |
