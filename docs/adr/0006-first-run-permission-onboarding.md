# 0006: First-run permissions onboarding

**Status:** Accepted
**Date:** 2026-12-03

## Context

[ADR 0004](0004-non-rpc-device-surfaces.md) settled that the Keyboard Test reads a platform
surface outside the Studio protocol, observer-only, and that Input Monitoring — the consent
macOS requires to observe keyboard input — is asked for **in context, when the test opens**.
The v2 spec's Constraints section said the same (*"Consent-first HID… requested only when the
Keyboard Test opens"*), and the shipped surface followed it.

Two facts, found by testing the shipped build on real hardware, broke that arrangement:

1. macOS records a **denial** and never prompts again. Once a person denies Input Monitoring,
   `IOHIDRequestAccess` is silent forever; the app can only tell them where the setting is.
2. A person therefore meets the permission at precisely the moment they wanted to *use* the
   Keyboard Test — the worst moment to be sent to System Settings to find a toggle that was
   denied months ago for a different reason, and to relaunch before it takes effect.

The owner's decision, after that test: offer the permission once at first run, before it is
needed, and make it reachable afterwards.

## Decision

A **first-run onboarding flow** offers Input Monitoring on its own screen. It is a screen a
person opens, not a gate:

- It appears **once** on first launch, records that it has been shown, and is **skippable on
  every step** (Esc included). Nothing in the app is blocked by it: the connect screen, Demo
  Mode and every route are reachable whether or not it was finished, and whether or not the
  permission was granted.
- It is **re-openable** from the Settings pane, which gains a Permissions row showing the
  current Input Monitoring state. The Keyboard Test keeps its own in-context consent card, so
  there are two routes to the same grant and no dead end.
- It asks for **only Input Monitoring**. Bluetooth needs no onboarding: macOS prompts on the
  first scan by itself, and there is no API to ask earlier.
- It **detects the grant live** (a short poll while the flow is on screen, plus a re-check when
  the app becomes active), because the person grants it in System Settings and comes back. It
  offers **Open System Settings** when the state is denied, since a denial cannot be re-prompted.

What this does **not** change, and this ADR is the record that these still bind:

- **No permission is requested at launch by the app itself.** The flow is user-opened; the app
  never raises a consent prompt on its own.
- **Input Monitoring stays optional.** Every surface except the Keyboard Test works without it,
  and the flow says so in the same words the in-context card uses.
- **It is a consent, not an entitlement.** `Signing/Tempered.entitlements` stays empty.
- **The observer still never seizes a device**, still watches only the session's own keyboard,
  and every decision about what to light stays pure logic behind the injectable seam.
- **Demo Mode still has no Keyboard Test**, granted permission or not: a synthetic keyboard
  cannot be tested and must not pretend.

## Consequences

**What gets easier.** A person can grant the one permission the Keyboard Test needs before they
meet it, in a screen that explains what it is for and what happens if they decline. The recorded
denial that produces a dead end becomes recoverable in two places instead of one.

**What gets harder.** There are now two routes to the same grant, and they can disagree about
wording if either changes alone — so both read one copy source and the flow's state machine is
unit-tested. The spec's "requested only when the Keyboard Test opens" is no longer literally
true; that sentence is amended by name in the spec's `## Amendments` (Amendment 3) rather than
quietly contradicted.

**We are committed to** the flow staying small: one permission, three steps, no feature
selection, no second preference. It is a consent screen, not a tour. The project has one
Settings preference and no accounts or telemetry, and onboarding does not become the place where
that changes.
